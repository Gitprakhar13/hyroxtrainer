import AuthKit
import DesignSystem
import HyroxCore
import SwiftUI

/// Friends (V4): the live tab for signed-up people, else a preview with
/// sample friends (guests, Explore the App, builds without the Core API).
struct FriendsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if case .signedIn(let user) = app.auth.state, !user.isGuest, app.social.isAvailable {
            LiveFriendsView()
        } else {
            FriendsPreview()
        }
    }
}

/// What the Friends tab looks like, with sample people, clearly marked.
struct FriendsPreview: View {
    @Environment(AppModel.self) private var app
    @State private var reactions: [Int: ReactionState] = [:]

    private struct Person { let initials, name: String; let done: Int; let ring, fg, bg: Color }
    private struct Post { let id: Int; let who, when, what, symbol: String; let fg, bg: Color; let reactions: ReactionState }

    private let people: [Person] = [
        Person(initials: "SR", name: "Sam", done: 5, ring: Palette.stations[4], fg: Palette.tealText, bg: Palette.tealTint),
        Person(initials: "PM", name: "Priya", done: 4, ring: Palette.accent, fg: Palette.accentText, bg: Palette.blueTint),
        Person(initials: "DT", name: "Dan", done: 3, ring: Palette.strength, fg: Palette.strengthText, bg: Palette.strengthTint),
        Person(initials: "MO", name: "Maya", done: 2, ring: Palette.sim, fg: Palette.sim, bg: Palette.simTint),
    ]

    private let feed: [Post] = [
        Post(id: 1, who: "Sam", when: "2 hours ago", what: "SkiErg 1 km best: 3:52", symbol: "trophy.fill",
             fg: Palette.accent, bg: Palette.blueTint,
             reactions: ReactionState(reactions: [.init(emoji: .fire, count: 3), .init(emoji: .clap, count: 1)])),
        Post(id: 2, who: "Priya", when: "Yesterday", what: "Full Hyrox sim · 1:31:40", symbol: "bolt.fill",
             fg: Palette.sim, bg: Palette.simTint,
             reactions: ReactionState(reactions: [.init(emoji: .muscle, count: 4), .init(emoji: .party, count: 3)])),
        Post(id: 3, who: "Dan", when: "Tuesday", what: "Long run · 16 km", symbol: "figure.run",
             fg: Palette.accent, bg: Palette.blueTint,
             reactions: ReactionState(reactions: [.init(emoji: .heart, count: 2)])),
    ]

    var body: some View {
        Screen(title: "Friends") {
            Button { invite() } label: {
                Image(systemName: "plus").font(Typo.headline)
                    .frame(width: 36, height: 36)
                    .foregroundStyle(Palette.onAccent)
                    .background(Palette.accent, in: Circle())
            }
            .accessibilityLabel("Invite a friend")
        } content: {
            HeroCard {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    HStack(spacing: Metrics.space3) {
                        HStack(spacing: -12) {
                            avatar("AL", fg: Palette.accentText, bg: .white).zIndex(1)
                            avatar("SR", fg: Palette.strengthText, bg: Palette.strengthTint)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Doubles team · Preview").font(Typo.captionStrong)
                                .foregroundStyle(Palette.onHeroSecondary)
                            Text("Train together").font(Typo.title3)
                        }
                        Spacer()
                    }
                    VStack(alignment: .leading, spacing: Metrics.space2) {
                        HStack {
                            Text("Team predicted 1:14:30")
                            Spacer()
                            Text("Goal 1:12:00")
                        }
                        .font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
                        GrowBar(fraction: 0.72)
                    }
                    if case .signedIn(let user) = app.auth.state, !user.isGuest {
                        Text("Friends need the HyroxTrainer service, which this build isn't set up for.")
                            .font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
                    } else {
                        Button("Sign Up to Add Friends") { app.startOwnPlan() }
                            .buttonStyle(.onHero)
                    }
                }
            }
            .riseIn()

            SectionTitle(title: "This week", detail: "sessions done")
            HStack(spacing: Metrics.space2) {
                ForEach(Array(people.enumerated()), id: \.offset) { i, p in
                    VStack(spacing: Metrics.space2) {
                        ZStack {
                            Circle().stroke(Palette.fill, lineWidth: 4)
                            DrawnArc(fraction: Double(p.done) / 5, color: p.ring, delay: 0.16 + Double(i) * 0.06)
                            Text(p.initials).font(Typo.captionStrong).foregroundStyle(p.fg)
                                .frame(width: 34, height: 34).background(p.bg, in: Circle())
                        }
                        .frame(width: 52, height: 52)
                        Text(p.name).font(Typo.captionStrong)
                        Text("\(p.done) of 5").font(Typo.micro).foregroundStyle(p.fg)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Metrics.space3)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(p.name), \(p.done) of 5 sessions")
                    .popIn(delay: 0.16 + Double(i) * 0.06)
                }
            }

            VStack(spacing: Metrics.space2) {
                ForEach(Array(feed.enumerated()), id: \.element.id) { i, post in
                    HStack(spacing: Metrics.space3) {
                        IconTile(post.symbol, color: post.fg, tint: post.bg, size: 42)
                        let state = reactions[post.id] ?? post.reactions
                        VStack(alignment: .leading, spacing: Metrics.space2) {
                            VStack(alignment: .leading, spacing: 1) {
                                (Text(post.who).fontWeight(.semibold).foregroundColor(Palette.textPrimary) + Text(" · \(post.when)"))
                                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                                Text(post.what).font(Typo.subheadStrong)
                            }
                            ReactionSummary(state: state)
                        }
                        Spacer()
                        ReactButton(state: state) { reactions[post.id] = state.setting($0) }
                    }
                    .padding(.horizontal, Metrics.space3)
                    .padding(.vertical, Metrics.space3)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                    .riseIn(i, delay: 0.42)
                }
            }
            Text("Preview with sample friends. Sign up to find and follow real people.")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity)
        }
    }

    private func invite() {
        if case .signedIn = app.auth.state { return }
        app.startOwnPlan()
    }

    private func avatar(_ initials: String, fg: Color, bg: Color) -> some View {
        Text(initials).font(Typo.subheadStrong).foregroundStyle(fg)
            .frame(width: 40, height: 40).background(bg, in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 2))
    }
}

/// A ring arc that draws in.
struct DrawnArc: View {
    let fraction: Double
    let color: Color
    var lineWidth: CGFloat = 4
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        Circle()
            .trim(from: 0, to: drawn ? fraction : 0)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .onAppear {
                withAnimation(reduceMotion ? Motion.reduced : .timingCurve(0.3, 0.7, 0.2, 1, duration: 0.7).delay(delay)) { drawn = true }
            }
    }
}

/// A white bar that grows from the left (team progress).
private struct GrowBar: View {
    let fraction: Double
    @State private var grown = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.onHeroFill)
                Capsule().fill(.white).frame(width: grown ? geo.size.width * fraction : 0)
            }
        }
        .frame(height: 10)
        .onAppear { withAnimation(.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.7).delay(0.2)) { grown = true } }
        .accessibilityHidden(true)
    }
}
