import DesignSystem
import Foundation
import HyroxCore
import Observation
import WorkoutActivity
import WorkoutCore
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// A live workout on the iPhone: the shared WorkoutClock, kept in step with
/// the lock screen Live Activity, so the buttons work the same from either
/// place, and the guide's voice.
@MainActor
@Observable
final class WorkoutRun {
    private(set) var clock: WorkoutClock
    /// Goes up at each moment in a step worth feeling, for the screen to vibrate.
    private(set) var taps = 0
    /// Whether the app is in the background, where the screen's own clock
    /// can't move the steps on.
    private var inBackground = false
    @ObservationIgnored private let mirror: WorkoutMirror
    @ObservationIgnored private let guide: WorkoutGuide
    @ObservationIgnored private var cueTimer: Task<Void, Never>?
    /// Notifications wait this long when the app keeps running, so they only
    /// sound if it stopped after all.
    static let backup: TimeInterval = 2

    init(plan: WorkoutPlan, now: Date = .now, mirror: WorkoutMirror? = nil, guide: WorkoutGuide? = nil) {
        clock = WorkoutClock(plan: plan, now: now)
        // Tests that bring their own mirror stay silent.
        self.guide = guide ?? (mirror == nil ? .live : .quiet)
        self.mirror = mirror ?? .live
    }

    var plan: WorkoutPlan { clock.plan }
    var current: Int { clock.current }
    var step: WorkoutPlan.Step { clock.step }
    var isLast: Bool { clock.isLast }
    var isPaused: Bool { clock.isPaused }
    var canGoBack: Bool { clock.canGoBack }
    /// Finish was pressed, here or on the lock screen: the workout screen
    /// shows the summary as soon as it can.
    var finishRequested: Bool { clock.isFinished }

    // MARK: Lifecycle

    func start() {
        mirror.start(plan.title, state(at: .now))
        guide.keepRunning(plan.kind)
        sayStart()
        restartCues()
    }

    /// The workout screen closed (saved or discarded): take it off the lock screen.
    func end() {
        cueTimer?.cancel()
        mirror.end()
        mirror.schedule([])
        guide.stop()
    }

    func setBackground(_ background: Bool) {
        guard background != inBackground else { return }
        inBackground = background
        if !background { catchUp(to: .now) }
        reschedule()
    }

    // MARK: Moving on

    /// Moves past every timed step whose clock has run out. True if it moved.
    @discardableResult
    func catchUp(to now: Date) -> Bool {
        // Checked on a copy: this runs every second, and writing the clock
        // back unchanged would redraw the screen.
        var next = clock
        guard next.catchUp(to: now) else { return false }
        clock = next
        publish()
        // After a while asleep, the step is well under way.
        if clock.spent(at: now) < 2 { sayStart() }
        return true
    }

    /// Next (or Skip rest, or Done). On the last step it's Finish: returns
    /// true and leaves the summary to the caller.
    @discardableResult
    func advance(now: Date = .now) -> Bool {
        if clock.advance(now: now) { return true }
        publish()
        sayStart()
        return false
    }

    /// Back to the step before, for a Next pressed too early.
    func goBack(now: Date = .now) {
        guard clock.canGoBack else { return }
        clock.goBack(now: now)
        publish()
    }

    func togglePause(now: Date = .now) {
        clock.togglePause(now: now)
        publish()
    }

    /// "+30 Seconds" on a rest.
    func addRest(_ seconds: Int = 30) {
        clock.addTime(seconds)
        publish()
    }

    func setReps(_ reps: Int, of step: Int) {
        clock.setReps(reps, of: step)
    }

    /// Stops the clock for the summary. `completed` is false when the
    /// workout was ended partway through a step.
    func finish(now: Date = .now, completed: Bool = true) {
        guard !clock.isFinished else { return }
        clock.finish(now: now, completed: completed)
        publish()
        if completed, let line = WorkoutClock.finishLine(guide.level()) { guide.say(line) }
    }

    // MARK: Voice

    /// While the phone is locked without a workout session, iOS puts the app
    /// to sleep and the notifications take over.
    private var canGuide: Bool { !inBackground || guide.isKeptRunning() }

    private func sayStart() {
        guard canGuide else { return }
        if let line = clock.startLine(guide.level()) { guide.say(line) }
    }

    /// Times the cues of the step on now, and moves on at its end. The screen's
    /// own clock does that too while it shows, but not with the phone locked.
    private func restartCues() {
        cueTimer?.cancel()
        let cues = clock.cues
        guard !cues.isEmpty else { return }
        cueTimer = Task { [weak self] in
            for (cue, date) in cues {
                let left = date.timeIntervalSinceNow
                if left > 0 { try? await Task.sleep(for: .seconds(left), tolerance: .milliseconds(20)) }
                guard !Task.isCancelled, let self else { return }
                // Missed while asleep: a late line would only confuse.
                self.play(cue, onTime: Date.now.timeIntervalSince(date) < 1, at: date)
            }
        }
    }

    private func play(_ cue: WorkoutClock.Cue, onTime: Bool, at date: Date) {
        if cue == .stepEnd { catchUp(to: max(.now, date)); return }
        guard onTime, canGuide else { return }
        // The screen counts the last three seconds itself.
        if cue != .countdown { taps += 1 }
        if let line = clock.line(for: cue, guide.level()) { guide.say(line) }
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

    func elapsed(at date: Date) -> TimeInterval { clock.elapsed(at: date) }

    func spent(at date: Date) -> TimeInterval { clock.spent(at: date) }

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
        let words = plan.words(at: current)
        return .init(step: current, stepCount: plan.steps.count, tag: step.tag, title: words.title,
                     detail: words.dose, cue: words.cue, action: words.action, figure: words.figure,
                     amount: step.kind == .changeover ? nil : step.amount, caption: words.caption,
                     stepStartedAt: clock.stepStartedAt, seconds: step.seconds,
                     elapsedFrom: clock.startedAt.addingTimeInterval(clock.pausedTotal), pausedAt: clock.pausedAt,
                     canPause: step.kind == .work && step.seconds != nil && !isLast,
                     upNext: isLast ? nil : WorkoutView.upNext(plan.steps[current + 1]),
                     isLast: isLast, isFinished: finishRequested, look: Self.look(of: step),
                     theme: ColorTheme.current.rawValue)
    }

    /// A buzz at the end of each timed step while the phone is locked,
    /// saying what's on now, up to the next step that waits for Next. The
    /// app is asleep then, so these are set up ahead.
    func cues(from now: Date) -> [WorkoutMirror.Cue] {
        guard inBackground, !isPaused, !finishRequested else { return [] }
        var cues: [WorkoutMirror.Cue] = []
        var index = current
        var start = clock.stepStartedAt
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
        restartCues()
    }

    private func reschedule() {
        let late = guide.isKeptRunning() ? Self.backup : 0
        mirror.schedule(cues(from: .now).map { .init(at: $0.at.addingTimeInterval(late), title: $0.title, body: $0.body) })
    }
}

/// The voice, and whatever keeps the app awake for it with the
/// phone locked. Tests use a quiet one.
struct WorkoutGuide {
    var level: @MainActor () -> VoiceLevel
    var say: @MainActor (String) -> Void
    var keepRunning: @MainActor (TrainingKind) -> Void
    var isKeptRunning: @MainActor () -> Bool
    var stop: @MainActor () -> Void

    static let quiet = WorkoutGuide(level: { .off }, say: { _ in }, keepRunning: { _ in },
                                    isKeptRunning: { false }, stop: {})

    @MainActor static var live: WorkoutGuide {
        #if os(iOS)
        let audio = WorkoutAudio(), keeper = WorkoutKeeper.shared
        return WorkoutGuide(level: { WorkoutAudio.level }, say: audio.say,
                            keepRunning: keeper.start, isKeptRunning: { keeper.isRunning },
                            stop: { audio.stop(); keeper.stop() })
        #else
        return .quiet
        #endif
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
