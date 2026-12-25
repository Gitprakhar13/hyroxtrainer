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

    /// Only `addTime` changes it, on the step that is on now.
    public private(set) var plan: WorkoutPlan
    public private(set) var startedAt: Date
    public private(set) var pausedAt: Date?
    public private(set) var pausedTotal: TimeInterval = 0
    /// Moved forward by any pause.
    public private(set) var stepStartedAt: Date
    public private(set) var current = 0
    public private(set) var isFinished = false
    public private(set) var splits: [Split] = []
    /// Reps the person corrected, by step. Optional, so a workout saved by an
    /// earlier version still opens.
    private var correctedReps: [Int: Int]?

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

    /// More time on a step with a clock ("+30 Seconds" on a rest).
    public mutating func addTime(_ seconds: Int) {
        guard !isFinished, let planned = step.seconds else { return }
        plan.steps[current].seconds = planned + seconds
    }

    // MARK: Reps really done

    /// The counted set just done, while the rest after it is on or the
    /// workout is over, so the reps can still be put right.
    public var lastCounted: Int? {
        guard isFinished || step.isBreak else { return nil }
        var index = isFinished ? current : current - 1
        // The pause to swap sides is part of the same set.
        while index >= 0, plan.steps[index].isBreak { index -= 1 }
        guard index >= 0, plan.steps[index].plannedReps != nil,
              splits.contains(where: { $0.step == index && $0.completed && $0.seconds >= Self.skippedUnder }) else { return nil }
        return index
    }

    public func reps(of index: Int) -> Int? { correctedReps?[index] ?? plan.steps[index].plannedReps }

    public mutating func setReps(_ reps: Int, of index: Int) {
        guard plan.steps[index].plannedReps != nil else { return }
        correctedReps = (correctedReps ?? [:]).merging([index: min(max(reps, 0), 999)]) { $1 }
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
        /// Halfway through a hold or a timed run.
        case halfway
        /// A counted set is taking twice as long as it should. Perhaps Done
        /// was forgotten.
        case nudge
        /// Three, two and one second left.
        case countdown
        case stepEnd
    }

    /// A shorter rest has no early warning. It would come right after the
    /// tap that started the rest.
    static let shortestRestWithWarning = 20
    /// Halfway through anything shorter is no news.
    static let shortestWorkWithHalfway = 40

    /// Twice the time a counted set should take.
    private var nudgeAfter: TimeInterval? {
        guard let reps = step.plannedReps, step.seconds == nil else { return nil }
        let count = step.amountCaption?.hasSuffix("each side") == true ? reps * 2 : reps
        return TimeInterval(max(60, count * 3 * 2))
    }

    /// The cues of the step on now, in order. Empty while paused. A step
    /// without a clock has only the nudge, and only when its reps are counted.
    public var cues: [(cue: Cue, at: Date)] {
        guard !isPaused, !isFinished else { return [] }
        guard let seconds = step.seconds else {
            return nudgeAfter.map { [(.nudge, stepStartedAt.addingTimeInterval($0))] } ?? []
        }
        let end = stepStartedAt.addingTimeInterval(TimeInterval(seconds))
        var out: [(cue: Cue, at: Date)] = []
        if step.isBreak, seconds >= Self.shortestRestWithWarning { out.append((.restEnding, end.addingTimeInterval(-10))) }
        if step.kind == .work, seconds >= Self.shortestWorkWithHalfway {
            out.append((.halfway, stepStartedAt.addingTimeInterval(TimeInterval(seconds) / 2)))
        }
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
                reps: done ? reps(of: split.step) : nil, distanceM: distance, durationS: seconds,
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
