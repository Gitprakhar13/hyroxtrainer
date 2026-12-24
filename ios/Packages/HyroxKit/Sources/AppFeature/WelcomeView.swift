import DesignSystem
import HyroxCore
import SwiftUI

// MARK: - Splash

/// Brand gradient, the logo popping in with its ring drawing segment by
/// segment, then the wordmark. Shown on a cold start for 0.7 seconds.
struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popped = false
    @State private var wordmark = false

    var body: some View {
        ZStack {
            Palette.brandGradient.ignoresSafeArea()

            VStack(spacing: Metrics.space6) {
                LogoMark(style: .white, animated: true)
                    .frame(width: 132, height: 132)
                    .scaleEffect(popped || reduceMotion ? 1 : 0.8)
                    .opacity(popped ? 1 : 0)
                VStack(spacing: Metrics.space2) {
                    Text("HyroxTrainer").font(Typo.largeTitle).kerning(-0.5)
                    Text("Every station. Every week. Race ready.")
                        .font(Typo.body).foregroundStyle(Palette.onHeroSecondary)
                }
                .multilineTextAlignment(.center)
                .opacity(wordmark ? 1 : 0)
                .offset(y: wordmark || reduceMotion ? 0 : 8)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Metrics.space6)
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : Motion.bouncy) { popped = true }
            withAnimation(reduceMotion ? Motion.reduced : Motion.smooth.delay(0.15)) { wordmark = true }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Intro

/// Three pages that introduce the idea, first launch only.
struct IntroView: View {
    var onFinish: () -> Void
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: onFinish)
                    .font(Typo.body)
                    .foregroundStyle(Palette.accentText)
                    .frame(minHeight: 44)
                    .padding(.horizontal, Metrics.space2)
            }
            .padding(.horizontal, Metrics.gutter)

            TabView(selection: $page) {
                IntroPage(title: "A plan built around race day",
                          text: "Base, build, peak and taper, sized to the weeks you have left. Every session has a reason.") {
                    PhaseBars()
                }
                .tag(0)
                IntroPage(title: "See all 8 stations at a glance",
                          text: "Each segment lights up when that station is on goal pace. The middle shows your predicted finish.") {
                    StationRing(lit: Array(repeating: true, count: 8), lineWidth: 18) {
                        VStack(spacing: 2) {
                            RollingNumber("1:26:40", font: Typo.numberLarge)
                            Text("predicted finish").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .frame(width: 240, height: 240)
                }
                .tag(1)
                IntroPage(title: "Changes you approve, friends who push you",
                          text: "Each week we suggest small tweaks. Nothing changes until you say yes.") {
                    FloatingBubbles()
                }
                .tag(2)
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #endif

            HStack(spacing: Metrics.space4) {
                HStack(spacing: Metrics.space2) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule()
                            .fill(i == page ? Palette.accent : Palette.separator)
                            .frame(width: i == page ? 24 : 8, height: 8)
                            .onTapGesture { withAnimation(Motion.smooth) { page = i } }
                    }
                }
                .animation(Motion.smooth, value: page)
                .accessibilityElement()
                .accessibilityLabel("Page \(page + 1) of 3")
                Spacer()
                Button(page < 2 ? "Next" : "Get Started") {
                    if page < 2 { withAnimation(Motion.smooth) { page += 1 } } else { onFinish() }
                }
                .font(Typo.headline)
                .padding(.horizontal, Metrics.space6)
                .frame(minHeight: Metrics.buttonHeight)
                .foregroundStyle(Palette.onAccent)
                .background(Palette.accent, in: Capsule())
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, Metrics.space5)
            .padding(.bottom, Metrics.space6)
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
    }
}

private struct IntroPage<Art: View>: View {
    let title: String
    let text: String
    @ViewBuilder var art: Art

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            art.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(title).font(Typo.largeTitle).kerning(-0.3)
            Text(text).font(Typo.body).foregroundStyle(Palette.textSecondary)
        }
        .padding(.horizontal, Metrics.gutter)
        .riseIn()
    }
}

/// Fifteen weeks of growing bars, colored by phase.
private struct PhaseBars: View {
    private let heights: [CGFloat] = [40, 52, 64, 72, 90, 104, 120, 138, 154, 170, 186, 200, 214, 160, 120]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    var body: some View {
        HStack(alignment: .bottom, spacing: Metrics.space2) {
            ForEach(Array(heights.enumerated()), id: \.offset) { i, h in
                Capsule()
                    .fill(Palette.phase(i < 4 ? "base" : i < 10 ? "build" : i < 13 ? "peak" : "taper"))
                    .frame(width: 14, height: grown ? h : 8)
                    .animation(reduceMotion ? Motion.reduced : Motion.snappy.delay(Double(i) * 0.035), value: grown)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Metrics.space10)
        .onAppear { grown = true }
        .accessibilityHidden(true)
    }
}

/// Three cards floating up: a friend's result, a suggested change, a team.
private struct FloatingBubbles: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space5) {
            bubble("AL", "Alex finished a sim", "1:28:10 · new best", Palette.accentText, Palette.blueTint, delay: 0)
            bubble("+1", "Add a fourth round?", "You held pace on all 4", Palette.tealText, Palette.tealTint, delay: 0.14)
                .padding(.leading, 60)
            bubble("SK", "Sam joined your Doubles", "Team goal 1:15:00", Palette.stationsKind, Palette.stationsTint, delay: 0.28)
                .padding(.leading, Metrics.space4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func bubble(_ initials: String, _ title: String, _ subtitle: String, _ fg: Color, _ bg: Color, delay: Double) -> some View {
        HStack(spacing: Metrics.space3) {
            Text(initials).font(Typo.subheadStrong).foregroundStyle(fg)
                .frame(width: 38, height: 38).background(bg, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typo.subheadStrong)
                Text(subtitle).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(.vertical, Metrics.space3)
        .padding(.horizontal, Metrics.space4)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .cardShadow()
        .popIn(delay: delay)
    }
}

// MARK: - Welcome

/// Logo, what the app does, and three ways in: Sign Up, Sign In, or explore
/// the sample plan with no account.
struct WelcomeView: View {
    var onSignUp: () -> Void
    var onSignIn: () -> Void
    var onExplore: () -> Void

    private let rows: [(String, String, String, Color, Color)] = [
        ("A plan around your race", "Sized to the weeks you have", "calendar", Palette.accent, Palette.blueTint),
        ("Every station on one ring", "See what is on pace and what is not", "circle.dashed", Palette.teal, Palette.tealTint),
        ("Train with friends", "Share weeks, race Doubles together", "person.2.fill", Palette.stationsKind, Palette.stationsTint),
    ]

    var body: some View {
        ZStack(alignment: .top) {
            Palette.background.ignoresSafeArea()
            // Welcome's one hero moment: the electric blue arc.
            Palette.hero
                .frame(height: 430)
                .clipShape(WelcomeArc())
                .ignoresSafeArea(edges: .top)

            VStack(spacing: Metrics.space5) {
                LogoMark()
                    .padding(Metrics.space4)
                    .frame(width: 84, height: 84)
                    .background(.white, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                    .popIn()
                    .padding(.top, Metrics.space8)
                VStack(spacing: Metrics.space2) {
                    Text("Train smarter for race day").font(Typo.largeTitle).kerning(-0.3)
                    Text("Build a plan in a minute, or try the full sample plan first.")
                        .font(Typo.body).foregroundStyle(Palette.onHeroSecondary)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .riseIn(delay: 0.16)

                VStack(spacing: Metrics.rowSpacing) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        HStack(spacing: Metrics.space3) {
                            IconTile(row.2, color: row.3, tint: row.4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.0).font(Typo.headline)
                                Text(row.1).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, Metrics.space3)
                        .padding(.horizontal, Metrics.space4)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                        .cardShadow()
                        .accessibilityElement(children: .combine)
                        .riseIn(i, delay: 0.24)
                    }
                }
                .foregroundStyle(Palette.textPrimary)
                .padding(.top, Metrics.space6)

                Spacer(minLength: 12)

                VStack(spacing: Metrics.space3) {
                    Button("Sign Up", action: onSignUp).buttonStyle(.primary)
                    Button("Sign In", action: onSignIn).buttonStyle(.secondary)
                    Button(action: onExplore) {
                        HStack(spacing: Metrics.space2) {
                            Text("Explore the App")
                            Image(systemName: "arrow.right").font(Typo.subheadStrong)
                        }
                        .font(Typo.headline)
                        .foregroundStyle(Palette.accentText)
                        .frame(maxWidth: .infinity, minHeight: Metrics.hitTarget)
                    }
                    .accessibilityHint("Try the sample plan with no account")
                }
                .riseIn(delay: 0.42)
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, Metrics.space5)
        }
    }
}

/// The curved bottom edge of the gradient on Welcome.
private struct WelcomeArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: .zero)
        p.addLine(to: CGPoint(x: rect.maxX, y: 0))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 70))
        p.addQuadCurve(to: CGPoint(x: 0, y: rect.maxY - 70), control: CGPoint(x: rect.midX, y: rect.maxY + 50))
        p.closeSubpath()
        return p
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Metrics.space2) {
            configuration.title
            configuration.icon
        }
    }
}

#Preview("Splash") { SplashView() }
#Preview("Intro") { IntroView(onFinish: {}) }
#Preview("Welcome") { WelcomeView(onSignUp: {}, onSignIn: {}, onExplore: {}) }
