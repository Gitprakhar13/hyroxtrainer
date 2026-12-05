import DesignSystem
import HyroxCore
import SwiftUI

/// Another person's profile: who they are, Follow, and as much of their
/// goal, week and workouts as their privacy settings allow.
struct PersonView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let person: Person
    @State private var profile: PersonProfile?
    @State private var loaded = false
    @State private var inviting = false
    @State private var reporting = false
    @State private var confirmBlock = false

    /// The freshest state of this person (follows change it).
    private var shown: Person {
        app.social.results.first { $0.id == person.id }
            ?? app.social.following.first { $0.id == person.id }
            ?? profile?.person ?? person
    }

    private var isMe: Bool { person.id == app.profile.me?.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                hero.riseIn()
                if let profile {
                    if profile.canTrainTogether {
                        Button { inviting = true } label: { Label("Train Together", systemImage: "figure.2.arms.open") }
                            .buttonStyle(TintButtonStyle(foreground: .white, background: Palette.teal))
                            .popIn(delay: 0.1)
                    }
                    if let goal = profile.goal { goalCard(goal).riseIn(delay: 0.12) }
                    if let week = profile.week { weekCard(week).riseIn(delay: 0.16) }
                    if let workouts = profile.workouts {
                        SectionTitle(title: "Recent workouts")
                        if workouts.isEmpty {
                            Text("No finished workouts yet.").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        }
                        ForEach(Array(workouts.enumerated()), id: \.element.id) { i, item in
                            FeedCard(item: item, showsAuthor: false).riseIn(min(i, 6), delay: 0.2)
                        }
                    } else if !isMe {
                        lockedCard.riseIn(delay: 0.16)
                    }
                } else if loaded {
                    Text(app.social.errorMessage ?? "This profile isn't available.")
                        .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(shown.handle ?? shown.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !isMe {
                ToolbarItem(placement: .primaryAction) { menu }
            }
        }
        .task(id: shown.following) {
            profile = await app.social.profile(person.id)
            loaded = true
        }
        .refreshable { profile = await app.social.profile(person.id) }
        .sheet(isPresented: $inviting) { TrainInviteSheet(partner: shown) }
        .sheet(isPresented: $reporting) { ReportSheet(person: shown) }
        .confirmationDialog("Block \(shown.name)?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task { if await app.social.block(shown) { dismiss() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You won't see each other anywhere in HyroxTrainer, follows between you end, and open invites are called off. They aren't told.")
        }
    }

    private var menu: some View {
        Menu {
            if shown.following == .accepted {
                Button(shown.muted ? "Unmute Workout Alerts" : "Mute Workout Alerts",
                       systemImage: shown.muted ? "bell" : "bell.slash") {
                    Task {
                        await app.social.setMuted(shown, !shown.muted)
                        profile = await app.social.profile(person.id)
                    }
                }
            }
            if shown.followsMe == .accepted {
                Button("Remove Follower", systemImage: "person.fill.xmark") { Task { await app.social.removeFollower(shown) } }
            }
            Button("Report", systemImage: "flag") { reporting = true }
            Button("Block", systemImage: "hand.raised", role: .destructive) { confirmBlock = true }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 17, weight: .semibold)).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("More")
    }

    // MARK: Hero

    private var hero: some View {
        GradientCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    PersonAvatar(person: shown, size: 64)
                        .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 2))
                        .popIn(delay: 0.06)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shown.name).font(.system(.title3, weight: .heavy)).lineLimit(2)
                        HStack(spacing: 6) {
                            if let handle = shown.handle { Text(handle) }
                            if shown.isPrivate { Label("Private", systemImage: "lock.fill").labelStyle(.titleAndIcon) }
                        }
                        .font(Typo.subhead).foregroundStyle(Palette.onGradientSecondary)
                        if shown.followsMe == .accepted { Text("Follows you").font(Typo.caption).foregroundStyle(Palette.onGradientSecondary) }
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    stat("\(profile?.followersCount ?? 0)", "followers")
                    stat("\(profile?.followingCount ?? 0)", "following")
                    if !isMe {
                        followControl.frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var followControl: some View {
        let p = shown
        Button {
            Task {
                if p.following == .none { await app.social.follow(p) } else { await app.social.unfollow(p) }
                profile = await app.social.profile(person.id)
            }
        } label: {
            Text(p.following == .accepted ? "Following" : p.following == .pending ? "Requested" : p.followsMe == .accepted ? "Follow Back" : "Follow")
                .font(.system(.subheadline, weight: .heavy))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(p.following == .none ? Palette.accentText : .white)
                .background(p.following == .none ? Color.white : .white.opacity(0.2), in: Capsule())
        }
        .buttonStyle(.plain)
        .animation(Motion.pop, value: p.following)
        .sensoryFeedback(.success, trigger: p.following)
        .accessibilityHint(p.following == .none ? (p.isPrivate ? "Sends a request they approve" : "") : "Tap to unfollow")
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(.headline, weight: .heavy)).monospacedDigit()
            Text(label).font(Typo.caption2).foregroundStyle(Palette.onGradientSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: Goal and week

    private func goalCard(_ goal: PersonProfile.Goal) -> some View {
        Card {
            HStack(spacing: 12) {
                IconTile("flag.checkered", color: Palette.accentText, tint: Palette.blueTint, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Race goal").font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                    Text(goalLine(goal)).font(.system(.subheadline, weight: .bold))
                    if let date = goal.raceDate {
                        Text(date.date().formatted(date: .abbreviated, time: .omitted)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Pill(goal.format.capitalized, foreground: Palette.tealText, background: Palette.tealTint)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func goalLine(_ goal: PersonProfile.Goal) -> String {
        if goal.type != "finish", let s = goal.targetSeconds { return "Under \(RaceTime.format(s))" }
        return "Finish strong"
    }

    private func weekCard(_ week: PersonProfile.Week) -> some View {
        Card {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Palette.fill, lineWidth: 6)
                    DrawnArc(fraction: week.planned > 0 ? min(1, Double(week.done) / Double(week.planned)) : 0,
                             color: week.done >= week.planned ? Palette.green : Palette.accent, lineWidth: 6, delay: 0.2)
                }
                .frame(width: 46, height: 46)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("This week").font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                    Text("\(week.done) of \(week.planned) sessions done").font(.system(.subheadline, weight: .bold))
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var lockedCard: some View {
        Card(background: Palette.blueTint) {
            HStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(Palette.accentText)
                Text(lockedText).font(Typo.subhead)
            }
        }
    }

    private var lockedText: String {
        switch shown.following {
        case .none: "Follow \(shown.name) to see their training."
        case .pending: "Once \(shown.name) approves your request, their training shows here."
        case .accepted: "\(shown.name) keeps their workouts private."
        }
    }
}

/// Report a person: a reason and an optional note. Reports are read by
/// people at HyroxTrainer, not by the app.
struct ReportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let person: Person
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var alsoBlock = true
    @State private var sent = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                if sent {
                    Section {
                        Label("Thanks. We'll take a look.", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.greenText)
                    }
                } else {
                    Section("Why are you reporting \(person.name)?") {
                        ForEach(ReportReason.allCases) { r in
                            Button { reason = r } label: {
                                HStack {
                                    Text(r.label).foregroundStyle(Palette.textPrimary)
                                    Spacer()
                                    if reason == r { Image(systemName: "checkmark").foregroundStyle(Palette.accent) }
                                }
                            }
                            .accessibilityAddTraits(reason == r ? .isSelected : [])
                        }
                    }
                    Section("Anything else (optional)") {
                        TextField("What happened", text: $details, axis: .vertical).lineLimit(2...5)
                    }
                    Section {
                        Toggle("Also block \(person.name)", isOn: $alsoBlock).tint(Palette.accent)
                    }
                    if let message = app.social.errorMessage {
                        Text(message).font(Typo.caption).foregroundStyle(Palette.warning)
                    }
                }
            }
            .navigationTitle("Report")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(sent ? "Done" : "Cancel") { dismiss() } }
                if !sent {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") {
                            guard let reason else { return }
                            Task {
                                working = true
                                if await app.social.report(person, reason: reason, details: details) {
                                    if alsoBlock { _ = await app.social.block(person) }
                                    sent = true
                                }
                                working = false
                            }
                        }
                        .disabled(reason == nil || working)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
