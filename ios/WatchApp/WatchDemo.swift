#if DEBUG
import Foundation
import HyroxCore
import WorkoutCore

/// Screens for the simulator without an iPhone or Apple Health: launch with
/// `-demo <screen>`. CI takes a picture of each one. Debug builds only.
@MainActor
struct WatchDemo {
    var schedule: WatchSchedule?
    var live: LiveWorkout?

    nonisolated static var screen: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: "-demo"), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static func fromLaunchArguments() -> WatchDemo? {
        guard let screen else { return nil }
        let today = WatchSchedule(accountId: UUID(), sessions: [DemoCoreAPI.race(on: .today), DemoCoreAPI.race(on: LocalDay.today.adding(days: 1))])
        switch screen {
        case "today": return WatchDemo(schedule: today)
        case "done":
            var done = today
            done.doneIds = [today.sessions[0].id]
            return WatchDemo(schedule: done)
        case "rest": return WatchDemo(schedule: WatchSchedule(accountId: UUID(), sessions: [today.sessions[1]]))
        case "signedOut": return WatchDemo(schedule: WatchSchedule(accountId: nil))
        case "warmup": return WatchDemo(live: live(steps: 0))
        case "run", "controls": return WatchDemo(live: live(at: .work, "run"))
        case "changeover": return WatchDemo(live: live(at: .changeover))
        case "station": return WatchDemo(live: live(at: .work, "sled_push"))
        case "reps": return WatchDemo(live: live(at: .work, "goblet_squat", in: strength))
        case "sides": return WatchDemo(live: live(at: .work, "split_squat", in: strength))
        case "setRest": return WatchDemo(live: live(at: .rest, in: strength))
        case "hold": return WatchDemo(live: live(at: .work, "plank", in: strength))
        case "easyRun":
            let run = live(at: .work, "run", in: strength)
            run.recorder.showDemo(heartRate: 122)
            return WatchDemo(live: run)
        case "finish", "save":
            var clock = clock(steps: 100)
            clock.finish(now: .now)
            return WatchDemo(live: LiveWorkout(demo: clock))
        default: return WatchDemo()
        }
    }

    private static var race: PlannedSession { DemoCoreAPI.race(on: .today) }
    private static var strength: PlannedSession { DemoCoreAPI.strength(on: .today) }

    private static func live(steps: Int) -> LiveWorkout { LiveWorkout(demo: clock(steps: steps)) }

    private static func live(at kind: WorkoutPlan.Step.Kind, _ exercise: String? = nil, in session: PlannedSession? = nil) -> LiveWorkout {
        let session = session ?? race
        let index = WorkoutPlan(session: session).steps
            .firstIndex { $0.kind == kind && !$0.isGetReady && (exercise == nil || $0.exerciseID == exercise) }
        return LiveWorkout(demo: clock(steps: index ?? 0, in: session))
    }

    /// A clock some steps in: 4 minutes for each exercise, 40 seconds to get
    /// to the next, and 25 seconds into the step on screen.
    private static func clock(steps: Int, in session: PlannedSession? = nil) -> WorkoutClock {
        let plan = WorkoutPlan(session: session ?? race)
        let count = min(steps, plan.steps.count - 1)
        let lengths = plan.steps.prefix(count).map { TimeInterval($0.seconds ?? ($0.isBreak ? 40 : 240)) }
        var now = Date.now.addingTimeInterval(-lengths.reduce(0, +) - 25)
        var clock = WorkoutClock(plan: plan, now: now)
        for length in lengths {
            now += length
            clock.advance(now: now)
        }
        return clock
    }
}
#endif
