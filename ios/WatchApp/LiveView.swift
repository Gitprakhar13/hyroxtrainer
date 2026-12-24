import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

/// The workout: the step on now, with pause and end one swipe to the left.
struct LiveView: View {
    let live: LiveWorkout
    @State private var page = Page.step

    private enum Page { case controls, step }

    var body: some View {
        TabView(selection: $page) {
            ControlsPage(live: live) { withAnimation(Motion.smooth) { page = .step } }
                .tag(Page.controls)
            StepPage(live: live)
                .tag(Page.step)
        }
        .tabViewStyle(.page)
    }
}

/// One step at a time: how long is left (or how long it's been), what to
/// do, and Next. A break is the deeper blue.
private struct StepPage: View {
    let live: LiveWorkout

    private var clock: WorkoutClock { live.clock }
    private var step: WorkoutPlan.Step { clock.step }

    var body: some View {
        // Ticks in time with the step, so its seconds turn over evenly.
        TimelineView(.periodic(from: clock.stepStartedAt, by: 1)) { context in
            VStack(alignment: .leading, spacing: Metrics.space1) {
                HStack {
                    Text(clock.isPaused ? "Paused" : step.tag).lineLimit(1)
                    Spacer(minLength: Metrics.space2)
                    if let rate = live.recorder.heartRate {
                        let word = Effort.word(heartRate: rate, max: live.recorder.maxHeartRate)
                        Label(word, systemImage: "heart.fill")
                            .lineLimit(1)
                            .accessibilityLabel("Heart rate says \(word)")
                    }
                }
                .font(Typo.caption)
                .foregroundStyle(Palette.onHeroSecondary)

                Text(WorkoutClock.text(shown(at: context.date)))
                    .font(Typo.numberLarge).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityLabel(step.seconds == nil ? "Time so far" : "Time left")
                    .accessibilityValue(WorkoutClock.text(shown(at: context.date)))

                Text(step.title).font(Typo.headline).lineLimit(2).minimumScaleFactor(0.8)
                if let line { Text(line).font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary).lineLimit(2) }

                Spacer(minLength: 0)

                Button { live.next() } label: { Text(nextLabel) }
                    .buttonStyle(.onHero)
                    // Double tap thumb and finger, for hands on a sled.
                    .handGestureShortcut(.primaryAction)
                Text("Total \(WorkoutClock.text(clock.elapsed(at: context.date)))")
                    .font(Typo.caption).monospacedDigit()
                    .foregroundStyle(Palette.onHeroSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, Metrics.space2)
        .foregroundStyle(Palette.onHero)
        .containerBackground(step.isBreak ? Palette.heroDeep : Palette.hero, for: .tabView)
    }

    /// Counts down on a timed step, up on any other.
    private func shown(at date: Date) -> TimeInterval {
        let spent = clock.spent(at: date)
        return step.seconds.map { max(0, Double($0) - spent) } ?? spent
    }

    /// The dose ("1 km", "10 reps"), or what a break leads to.
    private var line: String? {
        if step.isBreak, !clock.isLast { return "Next: \(clock.plan.steps[clock.current + 1].title)" }
        guard step.seconds == nil, let amount = step.amount else { return step.detail.isEmpty ? nil : step.detail }
        return [amount, step.amountCaption].compactMap { $0 }.joined(separator: " ")
    }

    private var nextLabel: String {
        if clock.isLast { return "Finish" }
        if step.kind == .changeover { return "Go" }
        if step.isBreak { return "Skip Rest" }
        return step.seconds == nil ? "Done" : "Next"
    }
}

private struct ControlsPage: View {
    let live: LiveWorkout
    var onResume: () -> Void
    @State private var confirmEnd = false

    var body: some View {
        ScrollView {
            VStack(spacing: Metrics.space2) {
                Button {
                    live.togglePause()
                    if !live.clock.isPaused { onResume() }
                } label: {
                    Label(live.clock.isPaused ? "Resume" : "Pause", systemImage: live.clock.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.primary)
                Button { confirmEnd = true } label: { Label("End", systemImage: "xmark") }
                    .buttonStyle(.destructive)
                if !live.recorder.isRecording {
                    Text("Not saving to Apple Health. The timer still works, and your workout still goes to your plan.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Finish and Log It") { live.finish(completed: live.clock.isLast) }
            Button("Discard Workout", role: .destructive) { live.discard() }
            Button("Keep Going", role: .cancel) {}
        }
    }
}
