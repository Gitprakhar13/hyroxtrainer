import ActivityKit
import AppIntents
import DesignSystem
import SwiftUI
import WidgetKit
import WorkoutActivity

/// The live workout on the lock screen and in the Dynamic Island: the step,
/// its clock, what's next, and Pause and Next. Follows the design system:
/// electric blue like the workout screen (deep blue for breaks), white
/// numbers, white Next button.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(title: context.attributes.workoutTitle, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(WorkoutColors.base(context.state.look))
                .activitySystemActionForegroundColor(Palette.onHero)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.tag).font(Typo.caption).foregroundStyle(WorkoutColors.island)
                        Text(state.title).font(Typo.headline).lineLimit(1)
                    }
                    .padding(.leading, Metrics.space1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StepClock(state: state, isStale: stale)
                        .font(Typo.title)
                        .foregroundStyle(WorkoutColors.island)
                        .padding(.trailing, Metrics.space1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: Metrics.space2) {
                        StepBar(state: state, isStale: stale)
                        HStack(spacing: Metrics.space3) {
                            UpNext(state: state, isStale: stale)
                            Spacer(minLength: 0)
                            Controls(state: state, isStale: stale, size: 40)
                        }
                    }
                    .padding(.horizontal, Metrics.space1)
                }
            } compactLeading: {
                WorkoutColors.icon(state)
                    .foregroundStyle(WorkoutColors.island)
            } compactTrailing: {
                StepClock(state: state, isStale: stale, compact: true)
                    .font(Typo.caption)
                    .foregroundStyle(WorkoutColors.island)
                    .frame(maxWidth: 48)
            } minimal: {
                WorkoutColors.icon(state)
                    .foregroundStyle(WorkoutColors.island)
            }
            .keylineTint(WorkoutColors.island)
        }
    }
}

// MARK: - Lock screen

private struct LockScreenView: View {
    let title: String
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.space2) {
                Text(state.isFinished ? "Done" : state.tag)
                    .font(Typo.caption)
                    .padding(.horizontal, Metrics.space2).padding(.vertical, Metrics.space1)
                    .background(Palette.onHeroFill, in: Capsule())
                Text(title).font(Typo.caption).foregroundStyle(Palette.onHeroSecondary).lineLimit(1)
                Spacer(minLength: Metrics.space1)
                ElapsedClock(state: state).font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
                    .frame(width: 64, alignment: .trailing)
            }

            HStack(alignment: .center, spacing: Metrics.space3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.isFinished ? "Workout done" : state.title)
                        .font(Typo.title).lineLimit(1).minimumScaleFactor(0.8)
                    if state.isFinished {
                        Text("Open the app to save it").font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary)
                    } else if !state.detail.isEmpty {
                        Text(state.detail).font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: Metrics.space1)
                if !state.isFinished {
                    VStack(alignment: .trailing, spacing: 0) {
                        StepClock(state: state, isStale: isStale)
                            .font(Typo.numberLarge)
                        Text(caption).font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
                    }
                }
            }

            if !state.isFinished {
                StepBar(state: state, isStale: isStale)
                HStack(spacing: Metrics.space3) {
                    UpNext(state: state, isStale: isStale)
                    Spacer(minLength: 0)
                    Controls(state: state, isStale: isStale, size: 40)
                }
            }
        }
        .foregroundStyle(Palette.onHero)
        .padding(Metrics.space4)
        .background(WorkoutColors.base(state.look))
    }

    private var caption: String {
        if state.isPaused { return "paused" }
        if state.seconds != nil { return isStale ? "time's up" : "left" }
        return state.amountCaption ?? (state.amount == nil ? "at your pace" : "")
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
        .tint(Palette.onHero)
        .labelsHidden()
    }
}

private struct UpNext: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(isStale && !state.isPaused ? "Time's up · next" : "Up next")
                .font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
            Text(state.upNext ?? "Finish and log").font(Typo.subheadStrong).lineLimit(1)
        }
    }
}

/// Pause or Resume, and Next (Finish on the last step).
private struct Controls: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool
    let size: CGFloat

    var body: some View {
        HStack(spacing: Metrics.space2) {
            Button(intent: ToggleWorkoutPauseIntent(step: state.step)) {
                Image(systemName: state.isPaused ? "play.fill" : "pause.fill")
                    .font(Typo.headline)
                    .foregroundStyle(Palette.onHero)
                    .frame(width: size, height: size)
                    .background(Palette.onHeroFill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isPaused ? "Resume" : "Pause")

            Button(intent: NextWorkoutStepIntent(step: state.step)) {
                HStack(spacing: Metrics.space1) {
                    Text(state.isLast ? "Finish" : "Next")
                    Image(systemName: state.isLast ? "checkmark" : "arrow.right")
                }
                .font(Typo.subheadStrong)
                .foregroundStyle(Palette.hero)
                .padding(.horizontal, Metrics.space4)
                .frame(height: size)
                .background(Palette.onHero, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Colours

/// Same colours as the live workout screen (WorkoutView): electric blue
/// while working, deep blue for rest. The Dynamic Island is always dark, so
/// its accents use the accent blue's dark value.
enum WorkoutColors {
    static let island = Palette.accent

    static func base(_ look: WorkoutActivityAttributes.Look) -> Color {
        look == .rest ? Palette.heroDeep : Palette.hero
    }

    @ViewBuilder
    static func icon(_ state: WorkoutActivityAttributes.ContentState) -> some View {
        if state.isFinished {
            Image(systemName: "checkmark.circle.fill")
        } else if state.isPaused {
            Image(systemName: "pause.circle.fill")
        } else if state.look == .rest || state.seconds != nil {
            Image(systemName: "timer")
        } else {
            GlyphView(.strength, size: 20)
        }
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
