import DesignSystem
import HyroxCore
import SwiftUI

// MARK: - Splash

/// Brand gradient, the logo popping in with its ring drawing segment by
/// segment, then the wordmark. Shown at launch for about 1.5 s.
struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popped = false
    @State private var wordmark = false

    var body: some View {
        ZStack {
            Palette.brandGradient.ignoresSafeArea()
            Circle().fill(.white.opacity(0.06)).frame(width: 520).offset(x: 160, y: -330)
            Circle().fill(.white.opacity(0.05)).frame(width: 360).offset(x: -150, y: 330)

            VStack(spacing: 22) {
                LogoMark(style: .white, animated: true)
                    .frame(width: 132, height: 132)
                    .scaleEffect(popped || reduceMotion ? 1 : 0.6)
                    .opacity(popped ? 1 : 0)
                VStack(spacing: 6) {
                    Text("HyroxTrainer").font(.system(size: 34, weight: .heavy)).kerning(-0.5)
                    Text("Every station. Every week. Race ready.")
                        .font(Typo.body).foregroundStyle(Palette.onGradientSecondary)
                }
                .multilineTextAlignment(.center)
                .opacity(wordmark ? 1 : 0)
                .offset(y: wordmark || reduceMotion ? 0 : 8)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : .spring(response: 0.42, dampingFraction: 0.6)) { popped = true }
            withAnimation(reduceMotion ? Motion.reduced : .easeOut(duration: 0.42).delay(0.82)) { wordmark = true }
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
                    .padding(.horizontal, 8)
            }
            .padding(.horizontal, 16)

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
                            Text("1:26:40").font(.system(size: 30, weight: .heavy)).monospacedDigit()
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

            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule()
                            .fill(i == page ? Palette.accent : Palette.separator)
                            .frame(width: i == page ? 24 : 8, height: 8)
                            .onTapGesture { withAnimation(Motion.slide) { page = i } }
                    }
                }
                .animation(.easeOut(duration: 0.26), value: page)
                .accessibilityElement()
                .accessibilityLabel("Page \(page + 1) of 3")
                Spacer()
                Button(page < 2 ? "Next" : "Get Started") {
                    if page < 2 { withAnimation(Motion.slide) { page += 1 } } else { onFinish() }
                }
                .font(.headline)
                .padding(.horizontal, 28)
                .frame(minHeight: 50)
                .foregroundStyle(Palette.onAccent)
                .background(Palette.accent, in: Capsule())
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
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
        VStack(alignment: .leading, spacing: 10) {
            art.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(title).font(.system(size: 30, weight: .heavy)).kerning(-0.3)
            Text(text).font(Typo.body).foregroundStyle(Palette.textSecondary)
        }
        .padding(.horizontal, 24)
        .riseIn()
    }
}

/// Fifteen weeks of growing bars, colored by phase.
private struct PhaseBars: View {
    private let heights: [CGFloat] = [40, 52, 64, 72, 90, 104, 120, 138, 154, 170, 186, 200, 214, 160, 120]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(heights.enumerated()), id: \.offset) { i, h in
                Capsule()
                    .fill(Palette.phase(i < 4 ? "base" : i < 10 ? "build" : i < 13 ? "peak" : "taper"))
                    .frame(width: 14, height: grown ? h : 8)
                    .animation(reduceMotion ? Motion.reduced : Motion.pop.delay(Double(i) * 0.035), value: grown)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 40)
        .onAppear { grown = true }
        .accessibilityHidden(true)
    }
}

/// Three cards floating up: a friend's result, a suggested change, a team.
private struct FloatingBubbles: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            bubble("AL", "Alex finished a sim", "1:28:10 · new best", Palette.accentText, Palette.blueTint, delay: 0)
            bubble("+1", "Add a fourth round?", "You held pace on all 4", Palette.tealText, Palette.tealTint, delay: 0.14)
                .padding(.leading, 60)
            bubble("SK", "Sam joined your Doubles", "Team goal 1:15:00", Palette.greenText, Palette.greenTint, delay: 0.28)
                .padding(.leading, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func bubble(_ initials: String, _ title: String, _ subtitle: String, _ fg: Color, _ bg: Color, delay: Double) -> some View {
        HStack(spacing: 10) {
            Text(initials).font(.system(size: 15, weight: .bold)).foregroundStyle(fg)
                .frame(width: 38, height: 38).background(bg, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(.subheadline, weight: .semibold))
                Text(subtitle).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Color(hex: 0x102850, opacity: 0.08), radius: 10, y: 6)
        .bobbing()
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
        ("Train with friends", "Share weeks, race Doubles together", "person.2.fill", Palette.green, Palette.greenTint),
    ]

    var body: some View {
        ZStack(alignment: .top) {
            Palette.background.ignoresSafeArea()
            Palette.brandGradient
                .frame(height: 430)
                .clipShape(WelcomeArc())
                .ignoresSafeArea(edges: .top)

            VStack(spacing: 18) {
                LogoMark()
                    .padding(14)
                    .frame(width: 84, height: 84)
                    .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .popIn()
                    .padding(.top, 36)
                VStack(spacing: 8) {
                    Text("Train smarter for race day").font(.system(size: 32, weight: .heavy)).kerning(-0.3)
                    Text("Build a plan in a minute, or try the full sample plan first.")
                        .font(Typo.body).foregroundStyle(.white.opacity(0.86))
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .riseIn(delay: 0.16)

                VStack(spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        HStack(spacing: 12) {
                            IconTile(row.2, color: row.3, tint: row.4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.0).font(.system(.callout, weight: .semibold))
                                Text(row.1).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 12)
                        .padding(.horizontal, 14)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: Color(hex: 0x102850, opacity: 0.07), radius: 9, y: 6)
                        .accessibilityElement(children: .combine)
                        .riseIn(i, delay: 0.24)
                    }
                }
                .foregroundStyle(Palette.textPrimary)
                .padding(.top, 22)

                Spacer(minLength: 12)

                VStack(spacing: 10) {
                    Button("Sign Up", action: onSignUp).buttonStyle(.primary)
                    Button("Sign In", action: onSignIn).buttonStyle(.secondary)
                    Button(action: onExplore) {
                        HStack(spacing: 6) {
                            Text("Explore the App")
                            Image(systemName: "arrow.right").font(.system(size: 15, weight: .bold))
                        }
                        .font(.headline)
                        .foregroundStyle(Palette.accentText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityHint("Try the sample plan with no account")
                }
                .riseIn(delay: 0.42)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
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
        HStack(spacing: 8) {
            configuration.title
            configuration.icon
        }
    }
}

#Preview("Splash") { SplashView() }
#Preview("Intro") { IntroView(onFinish: {}) }
#Preview("Welcome") { WelcomeView(onSignUp: {}, onSignIn: {}, onExplore: {}) }
