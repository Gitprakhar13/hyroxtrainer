import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// The live workout on the lock screen and in the Dynamic Island. The app
/// starts it from the workout screen and updates it whenever the step or
/// the pause changes; the clocks tick on their own from the dates here, so
/// the app doesn't need to run every second.
public struct WorkoutActivityAttributes: Hashable, Codable, Sendable {
    /// The colour of the step, matching the in-app gradients.
    public enum Look: String, Codable, Hashable, Sendable {
        /// Rest or recovery: deep blue to sea blue.
        case rest
        /// Warm-up and cool-down: blue.
        case easy
        /// Work on even exercises: blue to sky.
        case blue
        /// Work on odd exercises: teal.
        case teal
    }

    public struct ContentState: Codable, Hashable, Sendable {
        /// 0-based index of the step, passed back by the buttons.
        public var step: Int
        public var stepCount: Int
        /// "Round 3 of 8", "Set 2 of 3", "Rest".
        public var tag: String
        public var title: String
        /// "Set 1 of 3 · 16 kg", or empty.
        public var detail: String
        /// One line on how to do it, or empty.
        public var cue: String
        /// The button that moves on: "Done", "I'm Ready", "Finish".
        public var action: String
        /// The move to picture (MoveFigure id).
        public var figure: String?
        /// For a step without a clock: "10" over "reps".
        public var amount: String?
        /// Under the big number: "reps each side", "left", "so far".
        public var caption: String
        /// When the step's clock started, moved forward by any pause.
        public var stepStartedAt: Date
        /// Planned length, for a timed step.
        public var seconds: Int?
        /// When the workout started, moved forward by any pause, so the
        /// elapsed time counts up from here.
        public var elapsedFrom: Date
        /// Set while paused: the clocks stand still at this moment.
        public var pausedAt: Date?
        /// The clock ends this step by itself, so the one button is Pause.
        public var canPause: Bool
        /// "Walk · 1:30". Nil on the last step.
        public var upNext: String?
        public var isLast: Bool
        /// Finish was pressed: the workout waits in the app to be saved.
        public var isFinished: Bool
        public var look: Look
        /// The colours picked in the app (ColorTheme). The lock screen runs
        /// outside the app and can't read the choice itself.
        public var theme: String?

        public init(step: Int, stepCount: Int, tag: String, title: String, detail: String, cue: String = "",
                    action: String, figure: String? = nil, amount: String?, caption: String, stepStartedAt: Date, seconds: Int?, elapsedFrom: Date, pausedAt: Date?,
                    canPause: Bool, upNext: String?, isLast: Bool, isFinished: Bool, look: Look, theme: String? = nil) {
            self.step = step
            self.stepCount = stepCount
            self.tag = tag
            self.title = title
            self.detail = detail
            self.cue = cue
            self.action = action
            self.figure = figure
            self.amount = amount
            self.caption = caption
            self.canPause = canPause
            self.stepStartedAt = stepStartedAt
            self.seconds = seconds
            self.elapsedFrom = elapsedFrom
            self.pausedAt = pausedAt
            self.upNext = upNext
            self.isLast = isLast
            self.isFinished = isFinished
            self.look = look
            self.theme = theme
        }

        public var isPaused: Bool { pausedAt != nil }

        /// When a timed step's clock reaches 0.
        public var stepEndsAt: Date? { seconds.map { stepStartedAt.addingTimeInterval(TimeInterval($0)) } }

        /// Time left on a timed step at a moment (frozen while paused).
        public func remaining(at date: Date) -> TimeInterval? {
            seconds.map { max(0, TimeInterval($0) - max(0, (pausedAt ?? date).timeIntervalSince(stepStartedAt))) }
        }

        /// Workout time at a moment (frozen while paused).
        public func elapsed(at date: Date) -> TimeInterval {
            max(0, (pausedAt ?? date).timeIntervalSince(elapsedFrom))
        }

        /// The step's clock as a range for the system's ticking text and
        /// bar. Nil for a step without a clock, or while paused.
        public var runningRange: ClosedRange<Date>? {
            guard pausedAt == nil, !isFinished, let end = stepEndsAt, end > stepStartedAt else { return nil }
            return stepStartedAt...end
        }
    }

    /// The session's name, "Intervals" or "Station strength".
    public var workoutTitle: String

    public init(workoutTitle: String) {
        self.workoutTitle = workoutTitle
    }

    /// "1:30", "12:05", "1:02:10".
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

#if canImport(ActivityKit) && os(iOS)
extension WorkoutActivityAttributes: ActivityAttributes {}
#endif

/// What the lock screen buttons ask the app to do. `step` is the step the
/// lock screen showed when the button was pressed, so a press that arrives
/// after the workout already moved on doesn't skip a second step.
public enum WorkoutCommand: Equatable, Sendable {
    case togglePause(step: Int)
    case next(step: Int)
}

/// Hands the lock screen buttons' commands to the running app. The app sets
/// `handler` when it launches (also when iOS launches it in the background
/// for a button press).
@MainActor
public enum WorkoutCommandCenter {
    public static var handler: (@MainActor (WorkoutCommand) async -> Void)?

    public static func send(_ command: WorkoutCommand) async {
        await handler?(command)
    }
}
