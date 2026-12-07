import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit
import WorkoutActivity

/// The live workout on the lock screen and in the Dynamic Island: the step,
/// its clock, what's next, and Pause and Next. Colours follow the workout
/// screen's gradients (V4 blue, teal and green).
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(title: context.attributes.workoutTitle, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(WorkoutColors.base(context.state.look))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.tag).font(.caption2.weight(.bold)).foregroundStyle(WorkoutColors.mint)
                        Text(state.title).font(.headline.weight(.heavy)).lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StepClock(state: state, isStale: stale)
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(WorkoutColors.mint)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        StepBar(state: state, isStale: stale)
                        HStack(spacing: 10) {
                            UpNext(state: state, isStale: stale)
                            Spacer(minLength: 0)
                            Controls(state: state, isStale: stale, size: 40)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: WorkoutColors.symbol(state))
                    .foregroundStyle(WorkoutColors.mint)
            } compactTrailing: {
                StepClock(state: state, isStale: stale, compact: true)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(WorkoutColors.mint)
                    .frame(maxWidth: 48)
            } minimal: {
                Image(systemName: WorkoutColors.symbol(state))
                    .foregroundStyle(WorkoutColors.mint)
            }
            .keylineTint(WorkoutColors.mint)
        }
    }
}

// MARK: - Lock screen

private struct LockScreenView: View {
    let title: String
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(state.isFinished ? "Done" : state.tag)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.white.opacity(0.2), in: Capsule())
                Text(title).font(.caption.weight(.semibold)).opacity(0.85).lineLimit(1)
                Spacer(minLength: 4)
                ElapsedClock(state: state).font(.caption.weight(.bold)).opacity(0.85)
                    .frame(width: 60, alignment: .trailing)
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.isFinished ? "Workout done!" : state.title)
                        .font(.title3.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.8)
                    if state.isFinished {
                        Text("Open the app to save it").font(.footnote).opacity(0.85)
                    } else if !state.detail.isEmpty {
                        Text(state.detail).font(.footnote).opacity(0.85).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if !state.isFinished {
                    VStack(alignment: .trailing, spacing: 0) {
                        StepClock(state: state, isStale: isStale)
                            .font(.system(size: 30, weight: .heavy))
                        Text(caption).font(.caption2.weight(.semibold)).opacity(0.8)
                    }
                }
            }

            if !state.isFinished {
                StepBar(state: state, isStale: isStale)
                HStack(spacing: 10) {
                    UpNext(state: state, isStale: isStale)
                    Spacer(minLength: 0)
                    Controls(state: state, isStale: isStale, size: 40)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(WorkoutColors.gradient(state.look))
    }

    private var caption: String {
        if state.isPaused { return "paused" }
        if state.seconds != nil { return isStale ? "time's up" : "left" }
        return state.amountCaption ?? "at your pace"
    }
}

// MARK: - Pieces

/// The step's clock: ticking down for a timed step, the amount ("10")
/// for one without a clock.
private struct StepClock: View {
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
                Text(compact ? [amount, state.amountCaption].compactMap { $0 }.joined(separator: " ") : amount)
            } else {
                ElapsedClock(state: state)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .multilineTextAlignment(.trailing)
    }
}

/// Workout time so far, standing still while paused.
private struct ElapsedClock: View {
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        if state.isPaused || state.isFinished {
            Text(WorkoutActivityAttributes.clock(state.elapsed(at: .now))).monospacedDigit()
        } else {
            Text(state.elapsedFrom, style: .timer).monospacedDigit()
        }
    }
}

/// The step's clock as a bar (timed steps), or how far through the workout.
private struct StepBar: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if let range = state.runningRange, !isStale {
                ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            } else if let seconds = state.seconds, seconds > 0, let left = state.remaining(at: .now) {
                ProgressView(value: isStale && !state.isPaused ? 1 : 1 - left / Double(seconds))
            } else {
                ProgressView(value: Double(state.step) / Double(max(1, state.stepCount)))
            }
        }
        .progressViewStyle(.linear)
        .tint(.white)
        .labelsHidden()
    }
}

private struct UpNext: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(isStale && !state.isPaused ? "Time's up · next" : "Up next")
                .font(.caption2.weight(.bold)).opacity(0.75)
            Text(state.upNext ?? "Finish and log").font(.footnote.weight(.semibold)).lineLimit(1)
        }
    }
}

/// Pause or Resume, and Next (Finish on the last step).
private struct Controls: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool
    let size: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: ToggleWorkoutPauseIntent(step: state.step)) {
                Image(systemName: state.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(.white.opacity(0.22), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isPaused ? "Resume" : "Pause")

            Button(intent: NextWorkoutStepIntent(step: state.step)) {
                HStack(spacing: 4) {
                    Text(state.isLast ? "Finish" : "Next")
                    Image(systemName: state.isLast ? "checkmark" : "arrow.right")
                }
                .font(.system(size: size * 0.36, weight: .heavy))
                .foregroundStyle(WorkoutColors.buttonText)
                .padding(.horizontal, size * 0.4)
                .frame(height: size)
                .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Colours

/// The workout screen's gradients (WorkoutView.background).
enum WorkoutColors {
    static let mint = Color(hex: 0x4FD8C8)
    static let buttonText = Color(hex: 0x0A5BC4)

    static func stops(_ look: WorkoutActivityAttributes.Look) -> (UInt32, UInt32) {
        switch look {
        case .rest: (0x0A4A6E, 0x0B6F8F)
        case .easy: (0x0A4FB8, 0x0A66D8)
        case .blue: (0x0A66D8, 0x0E8FC9)
        case .teal: (0x0B8478, 0x0FA89A)
        }
    }

    static func base(_ look: WorkoutActivityAttributes.Look) -> Color { Color(hex: stops(look).0) }

    static func gradient(_ look: WorkoutActivityAttributes.Look) -> LinearGradient {
        let (a, b) = stops(look)
        return LinearGradient(colors: [Color(hex: a), Color(hex: b)],
                              startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1))
    }

    static func symbol(_ state: WorkoutActivityAttributes.ContentState) -> String {
        if state.isFinished { return "checkmark.circle.fill" }
        if state.isPaused { return "pause.circle.fill" }
        if state.look == .rest { return "wind" }
        return state.seconds != nil ? "timer" : "figure.strengthtraining.traditional"
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

#Preview("Lock screen", as: .content, using: WorkoutActivityAttributes(workoutTitle: "Intervals")) {
    WorkoutLiveActivity()
} contentStates: {
    WorkoutActivityAttributes.ContentState(
        step: 2, stepCount: 12, tag: "Round 2 of 6", title: "Jog", detail: "at 6:30 per km", amount: nil,
        amountCaption: nil, stepStartedAt: .now, seconds: 90, elapsedFrom: .now.addingTimeInterval(-420),
        pausedAt: nil, upNext: "Walk · 1:30", isLast: false, isFinished: false, look: .blue)
    WorkoutActivityAttributes.ContentState(
        step: 5, stepCount: 12, tag: "Set 2 of 3", title: "Goblet squat", detail: "16 kg · Hard effort (7 of 10)", amount: "10",
        amountCaption: "reps", stepStartedAt: .now, seconds: nil, elapsedFrom: .now.addingTimeInterval(-900),
        pausedAt: nil, upNext: "Rest · 1:00", isLast: false, isFinished: false, look: .teal)
}
