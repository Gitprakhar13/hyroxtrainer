import Foundation
import Observation
import WorkoutActivity
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// The clock of a live workout: which step is on, when it started, pauses,
/// and moving on. The workout screen draws it, and the lock screen Live
/// Activity mirrors it, so Pause and Next work the same from either place.
@MainActor
@Observable
final class WorkoutRun {
    let plan: WorkoutPlan
    private(set) var startedAt: Date
    private(set) var pausedAt: Date?
    private(set) var pausedTotal: TimeInterval = 0
    private(set) var stepStartedAt: Date
    private(set) var current = 0
    /// Finish was pressed on the lock screen: the workout screen shows the
    /// summary as soon as it can.
    private(set) var finishRequested = false
    /// Whether the app is in the background, where the screen's own clock
    /// can't move the steps on.
    private var inBackground = false
    @ObservationIgnored private let mirror: WorkoutMirror

    init(plan: WorkoutPlan, now: Date = .now, mirror: WorkoutMirror? = nil) {
        self.plan = plan
        startedAt = now
        stepStartedAt = now
        self.mirror = mirror ?? .live
    }

    var step: WorkoutPlan.Step { plan.steps[current] }
    var isLast: Bool { current == plan.steps.count - 1 }
    var isPaused: Bool { pausedAt != nil }

    // MARK: Lifecycle

    func start() {
        mirror.start(plan.title, state(at: .now))
    }

    /// The workout screen closed (saved or discarded): take it off the lock screen.
    func end() {
        mirror.end()
        mirror.schedule([])
    }

    func setBackground(_ background: Bool) {
        guard background != inBackground else { return }
        inBackground = background
        if !background { catchUp(to: .now) }
        reschedule()
    }

    // MARK: Moving on

    /// Moves past every timed step whose clock has run out, carrying the
    /// overshoot into the next one so the timer stays true after the app
    /// was in the background. Stops on a step without a clock, and on the
    /// last step (Finish stays the person's call). True if it moved.
    @discardableResult
    func catchUp(to now: Date) -> Bool {
        guard pausedAt == nil, !finishRequested else { return false }
        var next = current
        var start = stepStartedAt
        while next < plan.steps.count - 1, let seconds = plan.steps[next].seconds {
            let end = start.addingTimeInterval(TimeInterval(seconds))
            guard now >= end else { break }
            next += 1
            start = end
        }
        guard next != current else { return false }
        stepStartedAt = start
        current = next
        publish()
        return true
    }

    /// Next (or Skip rest, or Done). On the last step it's Finish: returns
    /// true and leaves the summary to the caller.
    @discardableResult
    func advance(now: Date = .now) -> Bool {
        if isLast { return true }
        if pausedAt != nil { resume(now: now) }
        current += 1
        stepStartedAt = now
        publish()
        return false
    }

    func togglePause(now: Date = .now) {
        if pausedAt != nil { resume(now: now) } else { pausedAt = now }
        publish()
    }

    private func resume(now: Date) {
        guard let pausedAt else { return }
        let paused = now.timeIntervalSince(pausedAt)
        pausedTotal += paused
        stepStartedAt = stepStartedAt.addingTimeInterval(paused)
        self.pausedAt = nil
    }

    /// Stops the clock for the summary.
    func finish(now: Date = .now) {
        if pausedAt == nil { pausedAt = now }
        finishRequested = true
        publish()
    }

    /// A lock screen button. The step it carries is the one the lock screen
    /// showed, so a late press never skips past where the person is.
    func handle(_ command: WorkoutCommand, now: Date = .now) {
        guard !finishRequested else { return }
        catchUp(to: now)
        switch command {
        case .togglePause:
            togglePause(now: now)
        case .next(let shown):
            guard current <= shown else { return }
            if advance(now: now) { finish(now: now) }
        }
    }

    // MARK: Time

    func elapsed(at date: Date) -> TimeInterval {
        max(0, (pausedAt ?? date).timeIntervalSince(startedAt) - pausedTotal)
    }

    func spent(at date: Date) -> TimeInterval {
        max(0, (pausedAt ?? date).timeIntervalSince(stepStartedAt))
    }

    func progress(of step: WorkoutPlan.Step, at date: Date) -> Double {
        guard let seconds = step.seconds, seconds > 0 else { return 0 }
        return min(1, spent(at: date) / Double(seconds))
    }

    func remaining(of step: WorkoutPlan.Step, at date: Date) -> TimeInterval? {
        step.seconds.map { max(0, Double($0) - spent(at: date)) }
    }

    // MARK: Lock screen

    static func look(of step: WorkoutPlan.Step) -> WorkoutActivityAttributes.Look {
        step.isBreak ? .rest : step.isEasy ? .easy : step.part.isMultiple(of: 2) ? .blue : .teal
    }

    func state(at now: Date) -> WorkoutActivityAttributes.ContentState {
        let step = self.step
        return .init(step: current, stepCount: plan.steps.count, tag: step.tag, title: step.title,
                     detail: step.detail, amount: step.amount, amountCaption: step.amountCaption,
                     stepStartedAt: stepStartedAt, seconds: step.seconds,
                     elapsedFrom: startedAt.addingTimeInterval(pausedTotal), pausedAt: pausedAt,
                     upNext: isLast ? nil : WorkoutView.upNext(plan.steps[current + 1]),
                     isLast: isLast, isFinished: finishRequested, look: Self.look(of: step))
    }

    /// A buzz at the end of each timed step while the phone is locked,
    /// saying what's on now, up to the next step that waits for Next. The
    /// app is asleep then, so these are set up ahead.
    func cues(from now: Date) -> [WorkoutMirror.Cue] {
        guard inBackground, pausedAt == nil, !finishRequested else { return [] }
        var cues: [WorkoutMirror.Cue] = []
        var index = current
        var start = stepStartedAt
        while index < plan.steps.count - 1, let seconds = plan.steps[index].seconds, cues.count < 20 {
            let end = start.addingTimeInterval(TimeInterval(seconds))
            let next = plan.steps[index + 1]
            if end > now {
                cues.append(.init(at: end, title: next.isBreak ? "\(next.title) now" : "Go: \(next.title)",
                                  body: WorkoutView.upNext(next)))
            }
            index += 1
            start = end
        }
        return cues
    }

    private func publish() {
        mirror.update(state(at: .now))
        reschedule()
    }

    private func reschedule() {
        mirror.schedule(cues(from: .now))
    }
}

/// Where a workout shows outside the app: the Live Activity and the step
/// cues. Tests use a quiet one.
struct WorkoutMirror {
    struct Cue: Equatable {
        var at: Date
        var title: String
        var body: String
    }

    var start: @MainActor (String, WorkoutActivityAttributes.ContentState) -> Void
    var update: @MainActor (WorkoutActivityAttributes.ContentState) -> Void
    var end: @MainActor () -> Void
    var schedule: @MainActor ([Cue]) -> Void

    static let quiet = WorkoutMirror(start: { _, _ in }, update: { _ in }, end: {}, schedule: { _ in })

    @MainActor static var live: WorkoutMirror {
        #if canImport(ActivityKit) && os(iOS)
        let box = LiveWorkoutActivity()
        return WorkoutMirror(start: box.start, update: box.update, end: box.end, schedule: WorkoutCues.schedule)
        #else
        return .quiet
        #endif
    }
}

#if canImport(ActivityKit) && os(iOS)
/// The ActivityKit side: one Live Activity per workout, updated in order.
@MainActor
final class LiveWorkoutActivity {
    private var activity: Activity<WorkoutActivityAttributes>?
    /// Updates run one after another so a quick Pause then Next lands in order.
    private var queue: Task<Void, Never>?

    func start(title: String, state: WorkoutActivityAttributes.ContentState) {
        Self.endAll()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity.request(attributes: WorkoutActivityAttributes(workoutTitle: title),
                                         content: Self.content(state), pushType: nil)
    }

    func update(_ state: WorkoutActivityAttributes.ContentState) {
        guard let activity else { return }
        let previous = queue
        queue = Task {
            await previous?.value
            await activity.update(Self.content(state))
        }
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        let previous = queue
        queue = Task {
            await previous?.value
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Clears any workout left on the lock screen, such as one from before
    /// the app was closed.
    static func endAll() {
        for activity in Activity<WorkoutActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// A timed step goes stale when its clock runs out, so the lock screen
    /// can say "Time's up" even if the app is asleep.
    private static func content(_ state: WorkoutActivityAttributes.ContentState)
        -> ActivityContent<WorkoutActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: state.runningRange?.upperBound.addingTimeInterval(1))
    }
}
#endif

#if canImport(UserNotifications)
/// Local notifications for the step changes while the phone is locked.
enum WorkoutCues {
    static let idPrefix = "workout-step-"
    static let kind = "workout-step"

    /// Each change replaces the last set, one after another.
    @MainActor private static var queue: Task<Void, Never>?

    @MainActor static func schedule(_ cues: [WorkoutMirror.Cue]) {
        let previous = queue
        queue = Task {
            await previous?.value
            let center = UNUserNotificationCenter.current()
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for (i, cue) in cues.enumerated() {
                let content = UNMutableNotificationContent()
                content.title = cue.title
                content.body = cue.body
                content.sound = .default
                content.userInfo = ["kind": kind]
                let wait = max(1, cue.at.timeIntervalSinceNow)
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: "\(idPrefix)\(i)", content: content, trigger: trigger))
            }
        }
    }
}
#endif
