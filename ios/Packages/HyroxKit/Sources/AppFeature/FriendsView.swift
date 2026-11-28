import AuthKit
import DesignSystem
import SwiftUI

/// Friends (V4). Invites and the shared feed arrive with the friends
/// backend; until then the tab shows what it will look like, clearly marked
/// as a preview.
struct FriendsView: View {
    @Environment(AppModel.self) private var app
    @State private var kudos: Set<Int> = []

    private struct Person { let initials, name: String; let done: Int; let ring, fg, bg: Color }
    private struct Post { let id: Int; let who, when, what, symbol: String; let fg, bg: Color; let count: Int }

    private let people: [Person] = [
        Person(initials: "SR", name: "Sam", done: 5, ring: Palette.stations[4], fg: Palette.tealText, bg: Palette.tealTint),
        Person(initials: "PM", name: "Priya", done: 4, ring: Palette.accent, fg: Palette.accentText, bg: Palette.blueTint),
        Person(initials: "DT", name: "Dan", done: 3, ring: Palette.green, fg: Palette.greenText, bg: Palette.greenTint),
        Person(initials: "MO", name: "Maya", done: 2, ring: Palette.sim, fg: Palette.sim, bg: Palette.simTint),
    ]

    private let feed: [Post] = [
        Post(id: 1, who: "Sam", when: "2 h ago", what: "SkiErg 1 km best: 3:52", symbol: "trophy.fill",
             fg: Palette.green, bg: Palette.greenTint, count: 4),
        Post(id: 2, who: "Priya", when: "Yesterday", what: "Full Hyrox sim · 1:31:40", symbol: "bolt.fill",
             fg: Palette.sim, bg: Palette.simTint, count: 7),
        Post(id: 3, who: "Dan", when: "Tuesday", what: "Long run · 16 km", symbol: "figure.run",
             fg: Palette.accent, bg: Palette.blueTint, count: 2),
    ]

    var body: some View {
        Screen(title: "Friends") {
            Button { invite() } label: {
                Image(systemName: "plus").font(.system(size: 17, weight: .bold))
                    .frame(width: 36, height: 36)
                    .foregroundStyle(Palette.onAccent)
                    .background(Palette.accent, in: Circle())
            }
            .accessibilityLabel("Invite a friend")
        } content: {
            GradientCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        HStack(spacing: -12) {
                            avatar("AL", fg: Color(hex: 0x0A5BC4), bg: .white).zIndex(1)
                            avatar("SR", fg: Color(hex: 0x0B6F65), bg: Color(hex: 0xE0F5F2))
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Doubles team · Preview").font(.system(.footnote, weight: .semibold))
                                .foregroundStyle(Palette.onGradientSecondary)
                            Text("Train together").font(.system(.title3, weight: .heavy))
                        }
                        Spacer()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Team predicted 1:14:30")
                            Spacer()
                            Text("Goal 1:12:00")
                        }
                        .font(Typo.caption).foregroundStyle(.white.opacity(0.9))
                        GrowBar(fraction: 0.72)
                    }
                    if case .signedIn = app.auth.state {
                        Text("Invites arrive in a coming build. Then your team's weeks show up here.")
                            .font(Typo.caption).foregroundStyle(Palette.onGradientSecondary)
                    } else {
                        Button("Sign In to Add Friends") { app.accountSheet = .signIn }
                            .buttonStyle(.onGradient)
                    }
                }
            }
            .riseIn()

            SectionTitle(title: "This week", detail: "sessions done")
            HStack(spacing: 8) {
                ForEach(Array(people.enumerated()), id: \.offset) { i, p in
                    VStack(spacing: 6) {
                        ZStack {
                            Circle().stroke(Palette.fill, lineWidth: 4)
                            DrawnArc(fraction: Double(p.done) / 5, color: p.ring, delay: 0.16 + Double(i) * 0.06)
                            Text(p.initials).font(.system(size: 13, weight: .heavy)).foregroundStyle(p.fg)
                                .frame(width: 34, height: 34).background(p.bg, in: Circle())
                        }
                        .frame(width: 52, height: 52)
                        Text(p.name).font(.system(.footnote, weight: .bold))
                        Text("\(p.done) of 5").font(.system(.caption, weight: .semibold)).foregroundStyle(p.fg)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(p.name), \(p.done) of 5 sessions")
                    .popIn(delay: 0.16 + Double(i) * 0.06)
                }
            }

            VStack(spacing: 8) {
                ForEach(Array(feed.enumerated()), id: \.element.id) { i, post in
                    HStack(spacing: 12) {
                        IconTile(post.symbol, color: post.fg, tint: post.bg, size: 42)
                        VStack(alignment: .leading, spacing: 1) {
                            (Text(post.who).fontWeight(.semibold).foregroundColor(Palette.textPrimary) + Text(" · \(post.when)"))
                                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                            Text(post.what).font(.system(.subheadline, weight: .bold))
                        }
                        Spacer()
                        KudosButton(count: post.count, isOn: kudos.contains(post.id)) {
                            if kudos.contains(post.id) { kudos.remove(post.id) } else { kudos.insert(post.id) }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .riseIn(i, delay: 0.42)
                }
            }
            Text("Preview with sample friends. Real invites are coming soon.")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity)
        }
    }

    private func invite() {
        if case .signedIn = app.auth.state { return }
        app.accountSheet = .signIn
    }

    private func avatar(_ initials: String, fg: Color, bg: Color) -> some View {
        Text(initials).font(.system(size: 14, weight: .heavy)).foregroundStyle(fg)
            .frame(width: 40, height: 40).background(bg, in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 2))
    }
}

/// A heart that pops when tapped, with the kudos count.
private struct KudosButton: View {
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
        .accessibilityLabel("Give kudos")
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white).frame(width: grown ? geo.size.width * fraction : 0)
            }
        }
        .frame(height: 10)
        .onAppear { withAnimation(.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.7).delay(0.2)) { grown = true } }
        .accessibilityHidden(true)
    }
}
