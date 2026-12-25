import Foundation
import HyroxCore

/// The clock of a live workout: which step is on, when it started, pauses,
/// moving on, and the time each finished step took. Plain dates and no
/// timers, so it stays right while the app sleeps. The iPhone's WorkoutRun
/// and the Watch app both run on it. Codable, so a workout survives the app
/// being closed.
public struct WorkoutClock: Codable, Sendable {
    /// The time one step took, without pauses.
    public struct Split: Equatable, Codable, Sendable {
        /// Index into the plan's steps.
        public var step: Int
        public var seconds: TimeInterval
        /// False for the step the workout was ended in.
        public var completed: Bool
    }

    public let plan: WorkoutPlan
    public private(set) var startedAt: Date
    public private(set) var pausedAt: Date?
    public private(set) var pausedTotal: TimeInterval = 0
    /// Moved forward by any pause.
    public private(set) var stepStartedAt: Date
    public private(set) var current = 0
    public private(set) var isFinished = false
    public private(set) var splits: [Split] = []

    public init(plan: WorkoutPlan, now: Date = .now) {
        self.plan = plan
        startedAt = now
        stepStartedAt = now
    }

    public var step: WorkoutPlan.Step { plan.steps[current] }
    public var isLast: Bool { current == plan.steps.count - 1 }
    public var isPaused: Bool { pausedAt != nil }

    // MARK: Moving on

    /// Moves past every timed step whose clock has run out, carrying the
    /// overshoot into the next one so the timer stays true after the app
    /// was in the background. Stops on a step without a clock, and on the
    /// last step (Finish stays the person's call). True if it moved.
    @discardableResult
    public mutating func catchUp(to now: Date) -> Bool {
        guard pausedAt == nil, !isFinished else { return false }
        let before = current
        while !isLast, let seconds = step.seconds {
            let end = stepStartedAt.addingTimeInterval(TimeInterval(seconds))
            guard now >= end else { break }
            moveOn(at: end)
        }
        return current != before
    }

    /// Next (or Skip rest, or Done). On the last step it's Finish: returns
    /// true and leaves finishing to the caller.
    @discardableResult
    public mutating func advance(now: Date = .now) -> Bool {
        if isLast || isFinished { return true }
        resume(now: now)
        moveOn(at: now)
        return false
    }

    public var canGoBack: Bool { current > 0 && !isFinished }

    /// Back to the step before, as if Next was never pressed: its time runs
    /// on and its split is saved when it is done again. A timed step whose
    /// clock has run out starts over instead, or it would move on at once.
    public mutating func goBack(now: Date = .now) {
        guard canGoBack else { return }
        resume(now: now)
        let earlier = splits.removeLast().seconds
        let since = spent(at: now)
        current -= 1
        let total = earlier + since
        let ranOut = step.seconds.map { total >= TimeInterval($0) } ?? false
        stepStartedAt = ranOut ? now : now.addingTimeInterval(-total)
    }

    private mutating func moveOn(at date: Date) {
        splits.append(Split(step: current, seconds: max(0, date.timeIntervalSince(stepStartedAt)), completed: true))
        current += 1
        stepStartedAt = date
    }

    public mutating func togglePause(now: Date = .now) {
        guard !isFinished else { return }
        if pausedAt != nil { resume(now: now) } else { pausedAt = now }
    }

    private mutating func resume(now: Date) {
        guard let pausedAt else { return }
        let paused = now.timeIntervalSince(pausedAt)
        pausedTotal += paused
        stepStartedAt = stepStartedAt.addingTimeInterval(paused)
        self.pausedAt = nil
    }

    /// Stops the clock for the summary. `completed` is false when the
    /// person ended the workout partway through the step.
    public mutating func finish(now: Date = .now, completed: Bool = true) {
        guard !isFinished else { return }
        if pausedAt == nil { pausedAt = now }
        splits.append(Split(step: current, seconds: spent(at: now), completed: completed))
        isFinished = true
    }

    // MARK: Time

    public func elapsed(at date: Date) -> TimeInterval {
        max(0, (pausedAt ?? date).timeIntervalSince(startedAt) - pausedTotal)
    }

    public func spent(at date: Date) -> TimeInterval {
        max(0, (pausedAt ?? date).timeIntervalSince(stepStartedAt))
    }

    /// When the step on now runs out by itself. Nil while paused, on a step
    /// without a clock and on the last step.
    public var stepEndsAt: Date? {
        guard !isPaused, !isFinished, !isLast, let seconds = step.seconds else { return nil }
        return stepStartedAt.addingTimeInterval(TimeInterval(seconds))
    }

    /// A moment in a timed step worth a tap on the wrist.
    public enum Cue: Equatable, Sendable {
        /// Ten seconds of rest left: time to get back in place.
        case restEnding
        /// Three, two and one second left.
        case countdown
        case stepEnd
    }

    /// A shorter rest has no early warning. It would come right after the
    /// tap that started the rest.
    static let shortestRestWithWarning = 20

    /// The cues of the step on now, in order. Empty while paused and on a
    /// step without a clock.
    public var cues: [(cue: Cue, at: Date)] {
        guard !isPaused, !isFinished, let seconds = step.seconds else { return [] }
        let end = stepStartedAt.addingTimeInterval(TimeInterval(seconds))
        var out: [(cue: Cue, at: Date)] = []
        if step.isBreak, seconds >= Self.shortestRestWithWarning { out.append((.restEnding, end.addingTimeInterval(-10))) }
        // Not in the step's first second, which has its own tap.
        for left in [3, 2, 1] where left < seconds { out.append((.countdown, end.addingTimeInterval(TimeInterval(-left)))) }
        out.append((.stepEnd, end))
        return out
    }

    /// Finished time by what it was spent on, for the summary.
    public struct Totals: Equatable, Sendable {
        public var runs: TimeInterval = 0
        /// Stations and strength work.
        public var exercises: TimeInterval = 0
        public var changeovers: TimeInterval = 0
        /// Rests and written recoveries.
        public var rests: TimeInterval = 0
    }

    public var totals: Totals {
        var t = Totals()
        for split in splits {
            let step = plan.steps[split.step]
            switch step.kind {
            case .work where step.dose.exerciseId == "run": t.runs += split.seconds
            case .work: t.exercises += split.seconds
            case .changeover: t.changeovers += split.seconds
            case .rest, .recovery: t.rests += split.seconds
            }
        }
        return t
    }

    /// Nobody left a workout running this long on one step: the Watch ran out
    /// of battery, or it was forgotten.
    static let abandonedAfter: TimeInterval = 3 * 3600

    /// Called when a saved workout is opened again. One that was left behind
    /// ends at the last thing the person did, so the hours since don't count.
    public mutating func closeIfAbandoned(now: Date) {
        guard !isFinished else { return }
        let last = pausedAt ?? stepStartedAt
        guard now.timeIntervalSince(last) > Self.abandonedAfter else { return }
        finish(now: last, completed: false)
    }

    /// "4:05", or "1:02:09" from an hour. Rounded, because screens redraw a
    /// hair before or after the full second.
    public static func text(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// How far through an exercise's own steps the workout is (0 to 1).
    public func fill(ofPart part: Int, at date: Date) -> Double {
        let mine = plan.steps.filter { $0.part == part && $0.isPartOfExercise }
        guard !mine.isEmpty else { return 0 }
        var done = Double(mine.filter { $0.id < current }.count)
        if step.part == part, step.isPartOfExercise { done += progress(at: date) }
        return min(1, done / Double(mine.count))
    }

    /// How much of the step's planned time is gone (0 to 1).
    public func progress(at date: Date) -> Double {
        guard let seconds = step.seconds, seconds > 0 else { return 0 }
        return min(1, spent(at: date) / Double(seconds))
    }

    /// Exercises seen through to their last step, or all of them once the
    /// workout ran to its end.
    public var partsDone: Int {
        guard splits.last?.completed == false else { return isFinished ? plan.parts.count : step.part }
        return plan.parts.indices.filter { part in
            plan.steps.last { $0.part == part && $0.isPartOfExercise }.map { $0.id < current } ?? false
        }.count
    }

    // MARK: Saving

    /// Quicker than this and a step was skipped, not done.
    static let skippedUnder: TimeInterval = 3
    /// The server's limit per workout.
    static let maxResults = 100

    /// What to save with the workout: the time of every exercise rep and
    /// changeover, in order. Rests aren't saved. The planned distance and
    /// reps are only claimed for a step that was seen through.
    public var results: [BlockResult] {
        var out: [BlockResult] = []
        for split in splits where split.seconds >= Self.skippedUnder {
            let step = plan.steps[split.step]
            guard step.kind == .work || step.kind == .changeover else { continue }
            let seconds = Int(split.seconds.rounded())
            // A timed step left early didn't cover its planned work.
            let done = split.completed && step.seconds.map { seconds >= $0 } ?? split.completed
            let distance = done ? step.dose.distanceM : nil
            out.append(BlockResult(
                blockId: step.dose.blockId, exerciseId: step.dose.exerciseId,
                kind: step.kind == .changeover ? .changeover : .work, position: out.count, round: step.round,
                reps: done ? step.dose.reps : nil, distanceM: distance, durationS: seconds,
                loadKg: step.dose.loadKg, paceSKm: Self.pace(step, distance: distance, seconds: split.seconds)))
            if out.count == Self.maxResults { break }
        }
        return out
    }

    /// Seconds per km for runs, when it's a believable pace.
    private static func pace(_ step: WorkoutPlan.Step, distance: Int?, seconds: TimeInterval) -> Int? {
        guard step.dose.exerciseId == "run", let distance, distance > 0 else { return nil }
        let pace = Int((seconds * 1000 / Double(distance)).rounded())
        return (120...1200).contains(pace) ? pace : nil
    }
}
