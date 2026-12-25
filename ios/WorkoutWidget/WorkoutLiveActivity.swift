import ActivityKit
import AppIntents
import DesignSystem
import SwiftUI
import WidgetKit
import WorkoutActivity

/// The live workout on the lock screen and in the Dynamic Island: what to do,
/// the one number that ends it, what's next, and one button. iOS cuts a card
/// off above 160 points, plays no looping animation, and only runs a button
/// once the phone is unlocked, so there is one big button and a still figure.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Palette.hero)
                .activitySystemActionForegroundColor(Palette.onHero)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                // One region across the whole width, laid out as on the lock screen.
                DynamicIslandExpandedRegion(.bottom) {
                    if state.isFinished { FinishedCard() } else { StepCard(state: state, isStale: stale) }
                }
            } compactLeading: {
                Text(state.isFinished ? "Done" : state.shortName).font(Typo.caption).lineLimit(1)
                    .foregroundStyle(WorkoutColors.island)
                    .frame(maxWidth: 72)
            } compactTrailing: {
                if state.isFinished {
                    Image(systemName: "checkmark").font(Typo.caption)
                } else {
                    StepNumber(state: state, isStale: stale, compact: true)
                        .font(Typo.caption)
                        .frame(maxWidth: 56)
                }
            } minimal: {
                if state.isFinished {
                    Image(systemName: "checkmark").font(Typo.caption)
                } else {
                    StepNumber(state: state, isStale: stale).font(Typo.caption)
                }
            }
            .keylineTint(WorkoutColors.island)
        }
    }
}

private struct LockScreenView: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        Group {
            if state.isFinished { FinishedCard() } else { StepCard(state: state, isStale: isStale) }
        }
        .padding(.horizontal, Metrics.space4)
        .padding(.vertical, Metrics.space3)
        // On an always-on screen the card goes dark and the words stay.
        .background { if isDimmed { Color.black } else { ScreenColor.blue.top } }
    }
}

// MARK: - Pieces

private struct StepCard: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    private var isTimeUp: Bool { isStale && !state.isPaused && state.seconds != nil }

    var body: some View {
        VStack(spacing: Metrics.space2) {
            HStack(spacing: Metrics.space2) {
                if let figure = MoveFigure(onHero: state.figure, size: Metrics.figureLock, isStill: true) { figure }
                VStack(alignment: .leading, spacing: 0) {
                    Text(isTimeUp ? "Time’s up" : state.title).font(Typo.headline)
                    if isTimeUp {
                        Text(state.title).font(Typo.caption)
                    } else {
                        if !state.detail.isEmpty { Text(state.detail).font(Typo.caption) }
                        if !state.cue.isEmpty { Text(state.cue).font(Typo.caption) }
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    StepNumber(state: state, isStale: isStale).font(Typo.largeTitle)
                    Text(state.isPaused ? "paused" : isTimeUp ? "" : state.caption).font(Typo.caption).lineLimit(1)
                }
                .frame(maxWidth: 110, alignment: .trailing)
            }
            if state.seconds != nil { StepBar(state: state, isStale: isStale) }
            HStack(spacing: Metrics.space3) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Up next").font(Typo.caption)
                    Text(state.upNext ?? "Finish and log").font(Typo.subheadStrong).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                button
            }
        }
        .foregroundStyle(Palette.onHero)
    }

    /// The one thing worth pressing: Resume while paused, Pause while a clock
    /// does the rest, and otherwise what moves on.
    @ViewBuilder
    private var button: some View {
        if state.isPaused || state.canPause && !isTimeUp {
            Button(intent: ToggleWorkoutPauseIntent(step: state.step)) { label(state.isPaused ? "Resume" : "Pause") }
                .buttonStyle(.plain)
        } else {
            Button(intent: NextWorkoutStepIntent(step: state.step)) { label(isTimeUp && state.canPause ? late : state.action) }
                .buttonStyle(.plain)
        }
    }

    /// Only when the app was asleep and couldn't move on by itself.
    private var late: String { state.upNext?.hasPrefix("Rest") == true ? "Start Rest" : "Next" }

    private func label(_ text: String) -> some View {
        Text(text).font(Typo.headline).lineLimit(1)
            .foregroundStyle(Palette.hero)
            .frame(width: 140, height: Metrics.buttonHeight)
            .background(Palette.onHero, in: Capsule())
    }
}

private struct FinishedCard: View {
    var body: some View {
        HStack(spacing: Metrics.space3) {
            Image(systemName: "checkmark.circle.fill").font(Typo.largeTitle)
            VStack(alignment: .leading, spacing: 0) {
                Text("Workout done").font(Typo.headline)
                Text("Open the app to save it").font(Typo.subhead)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Palette.onHero)
    }
}

/// What ends the step: the clock ticking down, the reps or the metres. With
/// none of those, the time so far.
private struct StepNumber: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool
    var compact = false

    var body: some View {
        Group {
            if let range = state.runningRange, !isStale {
                Text(timerInterval: range, countsDown: true)
            } else if let left = state.remaining(at: .now) {
                Text(WorkoutActivityAttributes.clock(isStale && !state.isPaused ? 0 : left))
            } else if let amount = state.amount {
                Text(compact && Int(amount) != nil ? "\(amount) reps" : amount)
            } else if let pausedAt = state.pausedAt {
                Text(WorkoutActivityAttributes.clock(max(0, pausedAt.timeIntervalSince(state.stepStartedAt))))
            } else {
                Text(state.stepStartedAt, style: .timer)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .multilineTextAlignment(.trailing)
    }
}

/// The step's clock as a bar. It moves by itself, without the app.
private struct StepBar: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if let range = state.runningRange, !isStale {
                ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            } else if let seconds = state.seconds, seconds > 0, let left = state.remaining(at: .now) {
                ProgressView(value: isStale && !state.isPaused ? 1 : 1 - left / Double(seconds))
            }
        }
        .progressViewStyle(.linear)
        .tint(Palette.onHero)
        .labelsHidden()
    }
}

/// The Dynamic Island is always black, so its accent is the lighter blue.
enum WorkoutColors {
    static let island = Color(hex: 0xAAB0FF)
}

private extension WorkoutActivityAttributes.ContentState {
    /// What fits beside the camera: "Rest", or the exercise.
    var shortName: String { look == .rest ? (title.hasPrefix("Next") ? "Rest" : title) : title }
}

#Preview("Lock screen", as: .content, using: WorkoutActivityAttributes(workoutTitle: "Strength")) {
    WorkoutLiveActivity()
} contentStates: {
    WorkoutActivityAttributes.ContentState(
        step: 2, stepCount: 12, tag: "Set 2 of 3", title: "Plank", detail: "Set 2 of 3", cue: "Shoulders to heels in one line",
        action: "Skip", figure: "plank", amount: nil, caption: "left", stepStartedAt: .now, seconds: 45,
        elapsedFrom: .now.addingTimeInterval(-420), pausedAt: nil, canPause: true, upNext: "Rest · 0:45",
        isLast: false, isFinished: false, look: .blue)
    WorkoutActivityAttributes.ContentState(
        step: 5, stepCount: 12, tag: "Set 1 of 3", title: "Goblet squat", detail: "Set 1 of 3 · 16 kg", cue: "Push the floor away",
        action: "Done", figure: "goblet_squat", amount: "30", caption: "reps", stepStartedAt: .now, seconds: nil,
        elapsedFrom: .now.addingTimeInterval(-900), pausedAt: nil, canPause: false, upNext: "Rest · 1:15",
        isLast: false, isFinished: false, look: .teal)
}
