import DesignSystem
import HyroxCore
import SwiftUI

/// The page people wait on while their plan is built: what goes into it, one
/// moving picture at a time from their own answers, and under it what the
/// server is really doing. It can be minimized; the build carries on.
struct BuildingView: View {
    let scenes: [BuildScene]
    let stage: PlanStore.BuildStage
    let started: Date
    var onMinimize: () -> Void
    @State private var opened = Date.now

    private var screen: ScreenColor { .main }
    private static let secondsPerScene = 5.0

    var body: some View {
        VStack(spacing: Metrics.space6) {
            TimelineView(.periodic(from: opened, by: Self.secondsPerScene)) { context in
                let turn = Int((context.date.timeIntervalSince(opened) / Self.secondsPerScene).rounded(.down))
                let index = max(turn, 0) % max(scenes.count, 1)
                VStack(spacing: Metrics.space5) {
                    if let scene = scenes[safe: index] {
                        BuildSceneView(scene: scene)
                            .id(scene.id)
                            // The old words leave before the new ones come,
                            // so two titles never overlap.
                            .transition(.asymmetric(insertion: .opacity.animation(Motion.reduced.delay(0.2)),
                                                    removal: .opacity.animation(Motion.reduced)))
                    }
                    dots(index)
                }
                .animation(Motion.smooth, value: index)
            }
            .frame(maxHeight: .infinity)

            VStack(spacing: Metrics.space4) {
                VStack(spacing: Metrics.space1) {
                    HStack(spacing: Metrics.space2) {
                        ProgressView().tint(screen.onTop)
                        Text(status).font(Typo.headline)
                    }
                    .accessibilityElement(children: .combine)
                    TimelineView(.periodic(from: started, by: 5)) { context in
                        Text(context.date.timeIntervalSince(started) > 120
                             ? "This one is taking a little longer than usual. You don't have to wait here."
                             : "About two minutes. You don't have to wait here.")
                            .font(Typo.subhead)
                    }
                }
                .multilineTextAlignment(.center)
                Button(action: onMinimize) { Label("Minimize", systemImage: "chevron.down") }
                    .buttonStyle(.onHero)
                    .accessibilityHint("Your plan keeps building while you use the app")
            }
        }
        .padding(Metrics.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(screen.onTop)
        .environment(\.screenColor, screen)
        .background(screen.top, ignoresSafeAreaEdges: .all)
    }

    private var status: String {
        switch stage {
        case .sending: "Sending your answers"
        case .waiting: "Waiting for your coach"
        case .writing: "Your coach is writing your plan"
        }
    }

    private func dots(_ index: Int) -> some View {
        HStack(spacing: Metrics.space2) {
            ForEach(scenes.indices, id: \.self) { i in
                Capsule().fill(i == index ? screen.onTop : screen.onTopFill)
                    .frame(width: i == index ? Metrics.space5 : Metrics.space2, height: Metrics.space2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One picture with its words.
private struct BuildSceneView: View {
    let scene: BuildScene

    var body: some View {
        VStack(spacing: Metrics.space5) {
            Group {
                switch scene.art {
                case .weeks(let count): RisingWeeks(count: count)
                case .race: RaceFilling()
                case .moves(let ids): Moves(ids: ids)
                }
            }
            .frame(height: 140)
            .accessibilityHidden(true)
            VStack(spacing: Metrics.space2) {
                Text(scene.title).font(Typo.largeTitle)
                Text(scene.detail).font(Typo.body)
            }
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.7)
            .riseIn(delay: 0.1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The weeks of the plan rising one after another.
private struct RisingWeeks: View {
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = false

    var body: some View {
        // A plan of half a year still fits.
        let bars = min(max(count, 1), 24)
        HStack(alignment: .bottom, spacing: Metrics.space1) {
            ForEach(0..<bars, id: \.self) { i in
                Capsule().fill(Palette.onHero)
                    .frame(maxWidth: Metrics.space3)
                    .frame(height: up || reduceMotion ? height(i, of: bars) : Metrics.space2)
                    .animation(reduceMotion ? nil : Motion.smooth.delay(Double(i) * 1.2 / Double(bars)), value: up)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .onAppear { up = true }
    }

    /// Climbs, then drops for the last weeks before the race.
    private func height(_ i: Int, of bars: Int) -> CGFloat {
        let place = Double(i + 1) / Double(bars)
        return 28 + 104 * (place <= 0.85 ? place / 0.85 : 1 - (place - 0.85) * 3)
    }
}

/// The race's 16 parts filling from start to finish.
private struct RaceFilling: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opened = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let done = reduceMotion ? 16 : min(context.date.timeIntervalSince(opened) / 3, 1) * 16
            let parts = (0..<16).map { TrackPart(isRun: $0.isMultiple(of: 2), fill: done - Double($0)) }
            VStack(spacing: Metrics.space5) {
                WhiteTile(move: "run")
                TrackLine(parts, current: min(Int(done), 15))
            }
        }
        .padding(.horizontal, Metrics.space4)
    }
}

/// People doing the moves, side by side.
private struct Moves: View {
    let ids: [String]

    var body: some View {
        HStack(spacing: Metrics.space3) {
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                WhiteTile(move: id).popIn(delay: Double(i) * 0.15)
            }
        }
    }
}

/// A moving figure on white, as on the live workout.
private struct WhiteTile: View {
    let move: String

    var body: some View {
        MoveFigure(move, size: Metrics.figureLarge, color: Palette.accent, ground: .white)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            // White in both themes, so the kit stays dark ink.
            .environment(\.colorScheme, .light)
    }
}

/// The minimized build, above the tab bar on every tab: still building,
/// ready to look at, or in need of Try Again. A tap opens its page.
struct PlanBuildBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.screenColor) private var screen

    var body: some View {
        // An error before anything was sent belongs to the questions.
        if app.plans.isBuildUnderWay {
            Button { app.showIntake = true } label: {
                HStack(spacing: Metrics.space3) {
                    icon.frame(width: Metrics.space6)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(Typo.subheadStrong)
                        Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, Metrics.space3)
                .padding(.vertical, Metrics.space2)
                .frame(minHeight: Metrics.hitTarget)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("planBuildBar")
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.space2)
            .background(Palette.background)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder private var icon: some View {
        switch app.plans.generation {
        case .ready:
            Image(systemName: "checkmark.circle.fill").font(Typo.title).foregroundStyle(Palette.successText).popIn()
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").font(Typo.headline).foregroundStyle(Palette.danger)
        default:
            ProgressView()
        }
    }

    private var title: String {
        switch app.plans.generation {
        case .ready: "Your plan is ready"
        case .failed: "Your plan isn't ready yet"
        default: "Building your plan"
        }
    }

    private var detail: String {
        switch app.plans.generation {
        case .ready: "Tap to see it"
        case .failed: "Tap to try again"
        default: app.plans.buildStage == .writing ? "Your coach is writing it" : "About two minutes"
        }
    }
}

extension View {
    /// Keeps a minimized build in sight at the bottom of a tab. Goes inside
    /// the tab's NavigationStack: around it, the page doesn't make room.
    func planBuildBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { PlanBuildBar() }
    }
}
