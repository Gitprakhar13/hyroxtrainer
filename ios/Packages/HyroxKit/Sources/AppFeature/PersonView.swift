import DesignSystem
import HyroxCore
import SwiftUI

/// Another person's profile: who they are, Follow, and as much of their
/// goal, week and workouts as their privacy settings allow.
struct PersonView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.screenColor) private var screen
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
            VStack(alignment: .leading, spacing: Metrics.space4) {
                hero
                    .padding(.top, Metrics.space3)
                    .colorTop(.friends)
                    .padding(.horizontal, -Metrics.gutter)
                if let profile {
                    if profile.canTrainTogether {
                        Button { inviting = true } label: { Label("Train Together", systemImage: "person.2.fill") }
                            .buttonStyle(.primary)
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
            .padding(.bottom, Metrics.space6)
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(shown.handle ?? shown.name)
        .colorBar(.friends, title: shown.handle ?? shown.name)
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
            Image(systemName: "ellipsis.circle").font(Typo.headline).foregroundStyle(screen.onTop).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("More")
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            HStack(spacing: Metrics.space4) {
                PersonAvatar(person: shown, size: 64)
                    .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 2))
                    .popIn(delay: 0.06)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown.name).font(Typo.title).lineLimit(2)
                    HStack(spacing: Metrics.space2) {
                        if let handle = shown.handle { Text(handle) }
                        if shown.isPrivate { Label("Private", systemImage: "lock.fill").labelStyle(.titleAndIcon) }
                    }
                    .font(Typo.subhead)
                    if shown.followsMe == .accepted { Text("Follows you").font(Typo.caption) }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: Metrics.space2) {
                stat("\(profile?.followersCount ?? 0)", "followers")
                stat("\(profile?.followingCount ?? 0)", "following")
                if !isMe {
                    followControl.frame(maxWidth: .infinity)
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
                .font(Typo.subheadStrong).lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(p.following == .none ? screen.onTopLabel : screen.onTop)
                .background(p.following == .none ? screen.onTop : screen.onTopFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .animation(Motion.snappy, value: p.following)
        .sensoryFeedback(.success, trigger: p.following)
        .accessibilityHint(p.following == .none ? (p.isPrivate ? "Sends a request they approve" : "") : "Tap to unfollow")
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(Typo.headline).monospacedDigit()
            Text(label).font(Typo.caption).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Metrics.space3)
        .background(screen.onTopFill, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
    }

    // MARK: Goal and week

    private func goalCard(_ goal: PersonProfile.Goal) -> some View {
        Card {
            HStack(spacing: Metrics.space3) {
                IconTile(.racePrep)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Race goal").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    Text(goalLine(goal)).font(Typo.subhead)
                    if let date = goal.raceDate {
                        Text(date.date().formatted(date: .abbreviated, time: .omitted)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Pill(goal.format.capitalized, foreground: Palette.textPrimary, background: Palette.fill)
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
            HStack(spacing: Metrics.space3) {
                ZStack {
                    Circle().stroke(Palette.fill, lineWidth: 6)
                    DrawnArc(fraction: week.planned > 0 ? min(1, Double(week.done) / Double(week.planned)) : 0,
                             color: ScreenColor.friends.accent, lineWidth: 6, delay: 0.2)
                }
                .frame(width: 40, height: 40)
                // Room for the line, half of which is outside the circle.
                .frame(width: 46, height: 46)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("This week").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    Text("\(week.done) of \(week.planned) sessions done").font(Typo.subhead)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var lockedCard: some View {
        Card {
            HStack(spacing: Metrics.space3) {
                Image(systemName: "lock.fill").font(Typo.title).foregroundStyle(ScreenColor.friends.text)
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
                        Label("Thanks. We'll take a look.", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.textPrimary)
                    }
                } else {
                    Section("Why are you reporting \(person.name)?") {
                        ForEach(ReportReason.allCases) { r in
                            Button { reason = r } label: {
                                HStack {
                                    Text(r.label).foregroundStyle(Palette.textPrimary)
                                    Spacer()
                                    if reason == r { Image(systemName: "checkmark").foregroundStyle(ScreenColor.friends.text) }
                                }
                            }
                            .accessibilityAddTraits(reason == r ? .isSelected : [])
                        }
                    }
                    Section("Anything else (optional)") {
                        TextField("What happened", text: $details, axis: .vertical).lineLimit(2...5)
                    }
                    Section {
                        Toggle("Also block \(person.name)", isOn: $alsoBlock).tint(ScreenColor.friends.accent)
                    }
                    if let message = app.social.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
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
