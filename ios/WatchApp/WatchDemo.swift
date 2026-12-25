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

    static func fromLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> WatchDemo? {
        guard let i = arguments.firstIndex(of: "-demo"), i + 1 < arguments.count else { return nil }
        let today = WatchSchedule(accountId: UUID(), sessions: [race(on: .today), race(on: LocalDay.today.adding(days: 1))])
        switch arguments[i + 1] {
        case "today": return WatchDemo(schedule: today)
        case "done":
            var done = today
            done.doneIds = [today.sessions[0].id]
            return WatchDemo(schedule: done)
        case "rest": return WatchDemo(schedule: WatchSchedule(accountId: UUID(), sessions: [today.sessions[1]]))
        case "signedOut": return WatchDemo(schedule: WatchSchedule(accountId: nil))
        case "warmup": return WatchDemo(live: live(steps: 0))
        case "run": return WatchDemo(live: live(at: .work, "run"))
        case "changeover": return WatchDemo(live: live(at: .changeover))
        case "station": return WatchDemo(live: live(at: .work, "sled_push"))
        case "finish":
            var clock = clock(steps: 100)
            clock.finish(now: .now)
            return WatchDemo(live: LiveWorkout(demo: clock))
        default: return WatchDemo()
        }
    }

    private static func live(steps: Int) -> LiveWorkout { LiveWorkout(demo: clock(steps: steps)) }

    private static func live(at kind: WorkoutPlan.Step.Kind, _ exercise: String? = nil) -> LiveWorkout {
        let steps = WorkoutPlan(session: race(on: .today)).steps
        return live(steps: steps.firstIndex { $0.kind == kind && (exercise == nil || $0.exerciseID == exercise) } ?? 0)
    }

    /// A clock some steps in: 4 minutes for each exercise, 40 seconds to get
    /// to the next, and 25 seconds into the step on screen.
    private static func clock(steps: Int) -> WorkoutClock {
        let plan = WorkoutPlan(session: race(on: .today))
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

    private static func race(on day: LocalDay) -> PlannedSession {
        func block(_ i: Int, _ id: String?, _ label: String, reps: Int? = nil, m: Int? = nil, s: Int? = nil, kg: Double? = nil) -> PlanBlock {
            PlanBlock(id: UUID(), position: i, exerciseId: id, label: label, sets: nil, reps: reps, distanceM: m,
                      durationS: s, loadKg: kg, targetPaceSKm: nil, targetRpe: nil, notes: nil)
        }
        return PlannedSession(
            id: UUID(), scheduledOn: day, type: "hyrox_sim", kind: .stations, title: "Half race simulation", targetMinutes: 50,
            targetRpe: 7, isKey: true, source: "generated", status: .planned, rationale: nil,
            blocks: [
                block(1, "mobility", "Warm-up", s: 300),
                block(2, "run", "Run 1", m: 1000), block(3, "skierg", "SkiErg", m: 1000),
                block(4, "run", "Run 2", m: 1000), block(5, "sled_push", "Sled push", m: 50, kg: 152),
                block(6, "run", "Run 3", m: 1000), block(7, "wall_balls", "Wall balls", reps: 50, kg: 6),
            ])
    }
}
#endif
