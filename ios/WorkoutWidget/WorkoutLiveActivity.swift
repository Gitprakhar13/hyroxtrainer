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
                // The figure and the number sit beside the camera. Below it there
                // is room for the words, the bar and the button, and no more.
                DynamicIslandExpandedRegion(.leading) {
                    if !state.isFinished, let figure = MoveFigure(onHero: state.figure, size: Metrics.hitTarget, isStill: true) { figure }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !state.isFinished { StepNumber(state: state, isStale: stale).font(Typo.largeTitle).foregroundStyle(Palette.onHero) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if state.isFinished { FinishedCard() } else { IslandCard(state: state, isStale: stale).padding(.horizontal, Metrics.space2) }
                }
            } compactLeading: {
                // A long name gives way to its set: half a name says nothing.
                ViewThatFits(in: .horizontal) {
                    Text(state.isFinished ? "Done" : state.shortName).fixedSize()
                    Text(state.tag.components(separatedBy: " · ").first ?? "").fixedSize()
                    Text(state.shortName).minimumScaleFactor(0.7)
                }
                .font(Typo.caption).lineLimit(1)
                .foregroundStyle(WorkoutColors.island)
                .frame(maxWidth: 80)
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
        // iOS cuts the card off at 160 points, so larger text can't grow it.
        .dynamicTypeSize(...DynamicTypeSize.large)
        // On an always-on screen the card goes dark and the words stay.
        .background { if isDimmed { Color.black } else { ScreenColor.blue.top } }
    }
}

// MARK: - Pieces

/// What it's called, with the clock's end shown once the app was asleep and
/// couldn't move on by itself.
private extension WorkoutActivityAttributes.ContentState {
    func isTimeUp(_ isStale: Bool) -> Bool { isStale && !isPaused && seconds != nil }
    var isRest: Bool { look == .rest }
    /// Under the title. In a rest the title already is what comes next.
    var second: String { isRest ? tag : detail }
}

private struct StepCard: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    private var isTimeUp: Bool { state.isTimeUp(isStale) }
    private var next: String { state.upNext ?? "Finish and log" }
    /// How to do it, or in a rest the dose of the next set: the longest words,
    /// so they get two lines beside the button.
    private var long: String { state.isRest ? state.detail : state.cue }

    var body: some View {
        VStack(spacing: state.seconds == nil ? Metrics.space2 : Metrics.space1) {
            HStack(spacing: Metrics.space2) {
                if let figure = MoveFigure(onHero: state.figure, size: Metrics.figureLock, isStill: true) { figure }
                VStack(alignment: .leading, spacing: 0) {
                    Text(isTimeUp ? "Time’s up" : state.title).font(Typo.headline)
                    let second = isTimeUp ? state.title : state.second
                    if !second.isEmpty {
                        // The set or part goes before the dose is cut short.
                        ViewThatFits(in: .horizontal) {
                            Text(second)
                            Text(second.components(separatedBy: " · ").dropFirst().joined(separator: " · "))
                            Text(second)
                        }
                        .font(Typo.caption)
                    }
                    if !state.isRest, !long.isEmpty { Text("Next: \(next)").font(Typo.caption) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    StepNumber(state: state, isStale: isStale).font(Typo.largeTitle)
                    Text(state.isPaused ? "paused" : isTimeUp ? "" : state.caption).font(Typo.caption).lineLimit(1)
                }
                .frame(maxWidth: 110, alignment: .trailing)
                // The words shorten before the clock shrinks.
                .layoutPriority(1)
            }
            if state.seconds != nil { StepBar(state: state, isStale: isStale) }
            HStack(spacing: Metrics.space3) {
                Group {
                    if long.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Up next").font(Typo.caption)
                            Text(next).font(Typo.subheadStrong).lineLimit(1)
                        }
                    } else {
                        Text(long).font(Typo.subhead).lineLimit(2).minimumScaleFactor(0.85)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                StepButton(state: state, isTimeUp: isTimeUp)
            }
        }
        .foregroundStyle(Palette.onHero)
    }
}

/// Under the camera, in the expanded Dynamic Island.
private struct IslandCard: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        let isTimeUp = state.isTimeUp(isStale)
        VStack(spacing: Metrics.space2) {
            if state.seconds != nil { StepBar(state: state, isStale: isStale) }
            HStack(spacing: Metrics.space3) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(isTimeUp ? "Time’s up" : state.title).font(Typo.headline)
                    Text(state.isRest ? state.detail : "Next: \(state.upNext ?? "Finish and log")").font(Typo.caption)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                StepButton(state: state, isTimeUp: isTimeUp)
            }
        }
        .foregroundStyle(Palette.onHero)
    }
}

/// The one thing worth pressing: Resume while paused, Pause while a clock
/// does the rest, and otherwise what moves on.
private struct StepButton: View {
    let state: WorkoutActivityAttributes.ContentState
    let isTimeUp: Bool

    var body: some View {
        Group {
            if state.isPaused || state.canPause && !isTimeUp {
                Button(intent: ToggleWorkoutPauseIntent(step: state.step)) { label(state.isPaused ? "Resume" : "Pause") }
            } else {
                Button(intent: NextWorkoutStepIntent(step: state.step)) { label(isTimeUp && state.canPause ? late : state.action) }
            }
        }
        .buttonStyle(.plain)
    }

    /// Only when the app was asleep and couldn't move on by itself.
    private var late: String { state.upNext?.hasPrefix("Rest") == true ? "Start Rest" : "Next" }

    private func label(_ text: String) -> some View {
        Text(text).font(Typo.headline).lineLimit(1)
            .foregroundStyle(Palette.hero)
            .frame(width: 124, height: Metrics.buttonHeight)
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
                // Without room kept for hours, which would make it smaller.
                Text(timerInterval: range, countsDown: true, showsHours: (state.seconds ?? 0) >= 3600)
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
