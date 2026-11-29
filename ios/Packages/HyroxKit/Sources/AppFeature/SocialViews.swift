import DesignSystem
import HyroxCore
import SwiftUI

// Shared pieces for the Friends tab, profiles and train together (V4:
// blue, teal and green, playful cards, 44 pt targets).

/// Their photo, else initials on a tint picked from their id.
struct PersonAvatar: View {
    @Environment(AppModel.self) private var app
    let person: Person
    var size: CGFloat = 44

    private var tints: (Color, Color) {
        let options: [(Color, Color)] = [(Palette.accentText, Palette.blueTint), (Palette.tealText, Palette.tealTint),
                                         (Palette.greenText, Palette.greenTint), (Palette.sim, Palette.simTint)]
        let n = person.id.uuidString.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return options[n % options.count]
    }

    var body: some View {
        ZStack {
            Circle().fill(tints.1)
            Text(person.initials).font(.system(size: size * 0.34, weight: .heavy)).foregroundStyle(tints.0)
            if let data = app.social.photos[person.id], let image = Image(photoData: data) {
                image.resizable().scaledToFill().transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: person.photoUpdatedAt) { await app.social.loadPhoto(for: person) }
        .accessibilityHidden(true)
    }
}

/// Follow, Requested, Following or Follow Back, as one capsule.
struct FollowButton: View {
    @Environment(AppModel.self) private var app
    let person: Person
    @State private var working = false
    @State private var confirmUnfollow = false

    private var label: (String, String) {
        switch person.following {
        case .accepted: ("Following", "checkmark")
        case .pending: ("Requested", "clock")
        case .none: (person.followsMe == .accepted ? "Follow Back" : "Follow", "plus")
        }
    }

    var body: some View {
        let on = person.following != .none
        Button {
            if on { confirmUnfollow = true } else { Task { working = true; await app.social.follow(person); working = false } }
        } label: {
            Label(label.0, systemImage: label.1)
                .font(.system(.subheadline, weight: .bold))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(on ? Palette.accentText : Palette.onAccent)
                .background(on ? Palette.blueTint : Palette.accent, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .opacity(working ? 0.6 : 1)
        .animation(Motion.pop, value: person.following)
        .sensoryFeedback(.success, trigger: person.following)
        .confirmationDialog(person.following == .pending ? "Take back your request?" : "Unfollow \(person.name)?",
                            isPresented: $confirmUnfollow, titleVisibility: .visible) {
            Button(person.following == .pending ? "Take Back Request" : "Unfollow", role: .destructive) {
                Task { await app.social.unfollow(person) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// A person in search results and lists: avatar, name, @username, button.
struct PersonRow<Trailing: View>: View {
    let person: Person
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink(value: person) {
                HStack(spacing: 12) {
                    PersonAvatar(person: person, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(person.name).font(.system(.subheadline, weight: .bold)).lineLimit(1)
                            if person.isPrivate {
                                Image(systemName: "lock.fill").font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Palette.textSecondary).accessibilityLabel("Private account")
                            }
                        }
                        if let handle = person.handle {
                            Text(handle).font(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
                        }
                        if person.followsMe == .accepted, person.following != .accepted {
                            Text("Follows you").font(Typo.caption2).foregroundStyle(Palette.tealText)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// One finished workout in the feed, with kudos.
struct FeedCard: View {
    @Environment(AppModel.self) private var app
    let item: FeedItem
    var showsAuthor = true

    private var style: (String, Color, Color) {
        switch item.trainingKind {
        case .run: (TrainingKind.run.symbol, Palette.accent, Palette.blueTint)
        case .strength: (TrainingKind.strength.symbol, Palette.teal, Palette.tealTint)
        case .stations: (TrainingKind.stations.symbol, Palette.sim, Palette.simTint)
        case .recovery: (TrainingKind.recovery.symbol, Palette.recovery, Palette.recoveryTint)
        default: ("figure.mixed.cardio", Palette.green, Palette.greenTint)
        }
    }

    var body: some View {
        let mine = item.user.id == app.profile.me?.id
        HStack(spacing: 12) {
            if showsAuthor {
                NavigationLink(value: item.user) {
                    ZStack(alignment: .bottomTrailing) {
                        PersonAvatar(person: item.user, size: 44)
                        Image(systemName: style.0).font(.system(size: 10, weight: .bold)).foregroundStyle(style.1)
                            .frame(width: 20, height: 20).background(style.2, in: Circle())
                            .overlay(Circle().stroke(Palette.card, lineWidth: 2))
                            .offset(x: 4, y: 4)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.user.name)'s profile")
            } else {
                IconTile(style.0, color: style.1, tint: style.2, size: 42)
            }
            VStack(alignment: .leading, spacing: 1) {
                (Text(showsAuthor ? (mine ? "You" : item.user.name) : "").fontWeight(.semibold).foregroundColor(Palette.textPrimary)
                 + Text(showsAuthor ? " · " : "") + Text(item.completedAt, format: .relative(presentation: .named)))
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
                Text(item.title).font(.system(.subheadline, weight: .bold)).lineLimit(2)
                let detail = item.detail(metric: Locale.current.measurementSystem != .us)
                if !detail.isEmpty { Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if mine {
                if item.kudosCount > 0 {
                    Label("\(item.kudosCount)", systemImage: "heart.fill")
                        .font(.system(.footnote, weight: .heavy)).foregroundStyle(Palette.accentText)
                        .accessibilityLabel("\(item.kudosCount) kudos")
                }
            } else {
                KudosButton(count: item.kudosCount - (item.kudosByMe ? 1 : 0), isOn: item.kudosByMe) {
                    Task { await app.social.toggleKudos(item) }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// A train-together invite: who, what, when, where, and the answer buttons.
struct InviteCard: View {
    @Environment(AppModel.self) private var app
    let invite: TrainInvite

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let other = invite.with {
                    PersonAvatar(person: other, size: 40)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(headline).font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.tealText)
                    Text(invite.title).font(.system(.subheadline, weight: .bold)).lineLimit(2)
                    Text(whenWhere).font(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                if invite.status == .accepted { Pill("On", symbol: "checkmark", foreground: Palette.greenText, background: Palette.greenTint) }
            }
            .accessibilityElement(children: .combine)
            if let note = invite.note {
                Text("\u{201C}\(note)\u{201D}").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
            }
            HStack(spacing: 8) {
                if invite.needsMyAnswer {
                    Button("I'm In") { Task { await app.social.answer(invite, .accept) } }
                        .buttonStyle(TintButtonStyle(foreground: .white, background: Palette.teal))
                    Button("Can't Make It") { Task { await app.social.answer(invite, .decline) } }
                        .buttonStyle(TintButtonStyle(foreground: Palette.textPrimary, background: Palette.fill))
                } else {
                    Button(invite.role == .host ? "Call It Off" : "Can't Make It Now") {
                        Task { await app.social.answer(invite, .cancel) }
                    }
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Palette.warning)
                    .frame(minHeight: 44)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.tealTint.opacity(0.6), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Palette.teal.opacity(0.25), lineWidth: 1))
    }

    private var headline: String {
        let name = invite.with?.name ?? "Your partner"
        switch (invite.role, invite.status) {
        case (.partner, .pending): return "\(name) invited you"
        case (.host, .pending): return "Waiting for \(name)"
        default: return "Training with \(name)"
        }
    }

    private var whenWhere: String {
        let when = invite.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        return [when, invite.place].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A heart that pops when tapped, with the kudos count.
struct KudosButton: View {
    /// Kudos from everyone else.
    let count: Int
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .bold))
                    .symbolEffect(.bounce, value: isOn)
                Text("\(count + (isOn ? 1 : 0))").font(.system(.footnote, weight: .heavy)).monospacedDigit()
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 48, minHeight: 44)
            .foregroundStyle(isOn ? Palette.onAccent : Palette.accentText)
            .background(isOn ? Palette.accent : Palette.blueTint, in: Capsule())
        }
        .buttonStyle(.plain)
        .animation(Motion.pop, value: isOn)
        .sensoryFeedback(.impact(weight: .light), trigger: isOn)
        .accessibilityLabel(isOn ? "Kudos given" : "Give kudos")
        .accessibilityValue("\(count + (isOn ? 1 : 0))")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
