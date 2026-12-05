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

/// One finished workout in the feed, with emoji reactions.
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
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    (Text(showsAuthor ? (mine ? "You" : item.user.name) : "").fontWeight(.semibold).foregroundColor(Palette.textPrimary)
                     + Text(showsAuthor ? " · " : "") + Text(item.completedAt, format: .relative(presentation: .named)))
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    Text(item.title).font(.system(.subheadline, weight: .bold)).lineLimit(2)
                    let detail = item.detail(metric: Locale.current.measurementSystem != .us)
                    if !detail.isEmpty { Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary) }
                }
                .accessibilityElement(children: .combine)
                if item.reactions.total > 0 {
                    ReactionSummary(state: item.reactions)
                        .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
                }
            }
            .animation(Motion.pop, value: item.reactions.total > 0)
            Spacer(minLength: 0)
            if !mine {
                ReactButton(state: item.reactions) { reaction in
                    Task { await app.social.react(item, reaction) }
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

/// The reactions on a workout: one chip per emoji with its count; yours
/// is tinted.
struct ReactionSummary: View {
    let state: ReactionState

    var body: some View {
        HStack(spacing: 4) {
            ForEach(state.reactions, id: \.emoji) { r in
                let mine = r.emoji == state.myReaction
                HStack(spacing: 3) {
                    Text(r.emoji.emoji).font(.system(size: 13))
                    Text("\(r.count)").font(.system(.caption, weight: .heavy)).monospacedDigit()
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 24)
                .foregroundStyle(mine ? Palette.accentText : Palette.textSecondary)
                .background(mine ? Palette.blueTint : Palette.fill, in: Capsule())
                .overlay(Capsule().stroke(mine ? Palette.accent.opacity(0.5) : .clear, lineWidth: 1))
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(Motion.pop, value: state)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reactions: " + state.reactions.map { "\($0.count) \($0.emoji.label)" }.joined(separator: ", "))
    }
}

/// React to someone's workout: tap for the emoji picker. Shows your
/// reaction once you've picked one.
struct ReactButton: View {
    let state: ReactionState
    let action: (Reaction?) -> Void
    @State private var picking = false

    var body: some View {
        Button { picking = true } label: {
            ZStack {
                if let mine = state.myReaction {
                    Text(mine.emoji).font(.system(size: 22)).transition(.scale.combined(with: .opacity))
                } else {
                    Image(systemName: "face.smiling").font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Palette.accentText)
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "plus").font(.system(size: 8, weight: .black))
                                .foregroundStyle(Palette.onAccent)
                                .frame(width: 13, height: 13).background(Palette.accent, in: Circle())
                                .offset(x: 5, y: -4)
                        }
                }
            }
            .frame(width: 44, height: 44)
            .background(state.myReaction == nil ? Palette.blueTint : Palette.accent.opacity(0.16), in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(Motion.pop, value: state.myReaction)
        .sensoryFeedback(.impact(weight: .light), trigger: state.myReaction)
        .popover(isPresented: $picking, arrowEdge: .bottom) {
            ReactionPicker(selected: state.myReaction) { reaction in
                picking = false
                action(reaction)
            }
            .presentationCompactAdaptation(.popover)
        }
        .accessibilityLabel(state.myReaction.map { "Your reaction, \($0.label)" } ?? "React")
        .accessibilityHint("Pick an emoji")
    }
}

/// The six emoji in a row. Tapping the one you picked takes it back.
struct ReactionPicker: View {
    let selected: Reaction?
    let pick: (Reaction?) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(Reaction.allCases.enumerated()), id: \.element) { i, reaction in
                let on = reaction == selected
                Button { pick(on ? nil : reaction) } label: {
                    Text(reaction.emoji).font(.system(size: 28))
                        .frame(width: 46, height: 46)
                        .background(on ? Palette.blueTint : .clear, in: Circle())
                        .overlay(Circle().stroke(on ? Palette.accent : .clear, lineWidth: 2))
                        .contentShape(Circle())
                }
                .buttonStyle(ReactionPressStyle())
                .popIn(delay: Double(i) * 0.03)
                .accessibilityLabel(reaction.label)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityHint(on ? "Takes your reaction back" : "")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

/// Emoji grow a little under your finger.
private struct ReactionPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 1.25 : 1)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

/// Mute or unmute the pushes about someone's finished workouts: a bell.
struct MuteButton: View {
    @Environment(AppModel.self) private var app
    let person: Person

    var body: some View {
        Button {
            Task { await app.social.setMuted(person, !person.muted) }
        } label: {
            Image(systemName: person.muted ? "bell.slash.fill" : "bell.fill")
                .font(.system(size: 14, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(person.muted ? Palette.textSecondary : Palette.accentText)
                .frame(width: 36, height: 36)
                .background(person.muted ? Palette.fill : Palette.blueTint, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: person.muted)
        .accessibilityLabel(person.muted ? "Workout alerts from \(person.name) are off" : "Workout alerts from \(person.name) are on")
        .accessibilityHint(person.muted ? "Turns them on" : "Mutes them. They aren't told.")
    }
}
