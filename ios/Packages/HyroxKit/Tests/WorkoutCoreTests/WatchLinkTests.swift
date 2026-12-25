import XCTest
@testable import HyroxCore
@testable import WorkoutCore

final class WatchLinkTests: XCTestCase {
    private let account = UUID()
    private let day = LocalDay(iso: "2026-12-24")!

    private func session(_ on: LocalDay, _ title: String = "Easy run", kind: TrainingKind = .run,
                         status: SessionStatus = .planned) -> PlannedSession {
        PlannedSession(id: UUID(), scheduledOn: on, type: "easy_run", kind: kind, title: title, targetMinutes: 30,
                       targetRpe: 4, isKey: false, source: "generated", status: status, rationale: nil, blocks: [])
    }

    private func plan(_ sessions: [PlannedSession]) -> PlanTree {
        PlanTree(id: UUID(), name: "Race plan", tier: "racer", status: .active, startDate: day, endDate: day.adding(days: 30),
                 currentVersion: 1, generator: "template", goal: nil, targets: nil, prediction: nil,
                 phases: [PlanPhase(id: UUID(), position: 1, type: "base", firstWeek: 1, lastWeek: 1, focus: nil,
                                    weeks: [PlanWeek(id: UUID(), number: 1, startDate: day, plannedLoad: 1, isDeload: false,
                                                     sessions: sessions)])])
    }

    func testScheduleKeepsOnlyTheDaysTheWatchNeeds() {
        let today = session(day), later = session(day.adding(days: 7)), old = session(day.adding(days: -7))
        let skipped = session(day.adding(days: -1), status: .skipped)
        let all = [later, today, skipped, old, session(day.adding(days: 8)), session(day.adding(days: -8)),
                   session(day, kind: .rest), session(day, status: .removed)]
        let s = WatchSchedule(accountId: account, plan: plan(all), today: day) { $0 == old.id }
        XCTAssertEqual(s.sessions.map(\.id), [old.id, skipped.id, today.id, later.id])
        XCTAssertEqual(s.doneIds, [old.id])
    }

    func testAScheduleFromAnOlderAppHasNoColors() throws {
        let new = WatchSchedule(accountId: account, theme: "lime")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(new)) as? [String: Any])
        XCTAssertEqual(json.removeValue(forKey: "theme") as? String, "lime")
        let old = try JSONDecoder().decode(WatchSchedule.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old, WatchSchedule(accountId: account))
    }

    func testToday() {
        let a = session(day, "Run"), b = session(day, "Strength"), next = session(day.adding(days: 1), "Stations")
        var s = WatchSchedule(accountId: account, sessions: [a, b, next])
        XCTAssertEqual(s.today(day), .session(a))
        s.doneIds = [a.id]
        XCTAssertEqual(s.today(day), .session(b))
        s.doneIds = [a.id, b.id]
        XCTAssertEqual(s.today(day), .done(next: next))
        XCTAssertEqual(s.today(day.adding(days: -1)), .rest(next: next))
        XCTAssertEqual(s.today(day.adding(days: 5)), .rest(next: nil))
        s.accountId = nil
        XCTAssertEqual(s.today(day), .signedOut)
    }

    func testEveryOtherWorkoutCanBeStartedToo() {
        let missed = session(day.adding(days: -3)), skipped = session(day.adding(days: -1), status: .skipped)
        let now = session(day), next = session(day.adding(days: 1))
        var s = WatchSchedule(accountId: account, sessions: [missed, skipped, now, next])
        XCTAssertEqual(s.others(day).upcoming, [next], "today's is on the card already")
        XCTAssertEqual(s.others(day).earlier, [skipped, missed], "newest first")
        s.doneIds = [now.id]
        XCTAssertEqual(s.others(day).upcoming, [now, next], "done today: it can be done again")
        XCTAssertEqual(WatchSchedule(accountId: account, sessions: [session(day, status: .skipped)]).today(day), .rest(next: nil),
                       "a skipped session isn't today's workout")
    }

    func testMessagesSurviveTheTrip() throws {
        let schedule = WatchSchedule(accountId: account, sessions: [session(day)], doneIds: [UUID()])
        XCTAssertEqual(WatchMessage.schedule(in: try WatchMessage.pack(schedule)), schedule)
        let workout = WatchWorkout(id: UUID(), accountId: account, request: CreateLogRequest(
            sessionId: UUID(), completedAt: Date(timeIntervalSinceReferenceDate: 800_000_000), kind: "run", status: .completed,
            durationMinutes: 30, rpe: 6, avgHr: 150, distanceM: 5000, source: "healthkit",
            blockResults: [BlockResult(exerciseId: "run", position: 0, durationS: 1800)]))
        XCTAssertEqual(WatchMessage.workout(in: try WatchMessage.pack(workout)), workout)
        XCTAssertNil(WatchMessage.workout(in: try WatchMessage.pack(schedule)))
        XCTAssertEqual(workout.idempotencyKey, "hk-\(workout.id.uuidString.lowercased())")
    }

    func testAWorkoutInProgressSurvivesTheAppClosing() throws {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var clock = WorkoutClock(plan: WorkoutPlan(sample: SamplePlan.racer().today), now: t0)
        clock.advance(now: t0 + 100)
        clock.togglePause(now: t0 + 110)
        let back = try JSONDecoder().decode(WorkoutClock.self, from: JSONEncoder().encode(clock))
        XCTAssertEqual(back.current, 1)
        XCTAssertEqual(back.splits, clock.splits)
        XCTAssertEqual(back.elapsed(at: t0 + 500), 110)
        XCTAssertEqual(back.plan.steps, clock.plan.steps)
    }

    func testTotalsAndTheNextAutomaticChange() {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var plan = WorkoutPlan(sample: SamplePlan.racer().today)
        plan.steps = WorkoutPlan.steps(for: [
            .init(label: "Run 1", exerciseId: "run", distanceM: 1000),
            .init(label: "Plank", exerciseId: "plank", durationS: 60),
            .init(label: "Run 2", exerciseId: "run", distanceM: 1000)], raceLike: true)
        var c = WorkoutClock(plan: plan, now: t0)
        XCTAssertNil(c.stepEndsAt, "a distance waits for Next")
        c.advance(now: t0 + 300)
        c.advance(now: t0 + 320)
        XCTAssertEqual(c.stepEndsAt, t0 + 380)
        c.togglePause(now: t0 + 330)
        XCTAssertNil(c.stepEndsAt)
        c.togglePause(now: t0 + 340)
        XCTAssertEqual(c.stepEndsAt, t0 + 390)
        c.catchUp(to: t0 + 395)
        c.advance(now: t0 + 400)
        c.finish(now: t0 + 700)
        XCTAssertEqual(c.totals, .init(runs: 600, exercises: 60, changeovers: 30, rests: 0))
        XCTAssertEqual(c.elapsed(at: t0 + 700), 690)
    }

    func testAForgottenWorkoutEndsWhereItWasLeft() {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var c = WorkoutClock(plan: WorkoutPlan(session: session(day)), now: t0)
        c.closeIfAbandoned(now: t0 + 3600)
        XCTAssertFalse(c.isFinished)
        c.togglePause(now: t0 + 1200)
        c.closeIfAbandoned(now: t0 + 9 * 3600)
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.elapsed(at: t0 + 9 * 3600), 1200)
    }

    func testAFinishedClockBecomesTheLog() {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let s = session(day)
        var c = WorkoutClock(plan: WorkoutPlan(session: s), now: t0)
        c.finish(now: t0 + 1790)
        let r = WatchWorkout(id: UUID(), accountId: account, clock: c, rpe: 6, hurt: true, averageHeartRate: 151.6,
                             distanceMeters: 0).request
        XCTAssertEqual(r.sessionId, s.id)
        XCTAssertEqual(r.completedAt, t0 + 1790)
        XCTAssertEqual(r.durationMinutes, 30)
        XCTAssertEqual(r.avgHr, 152)
        XCTAssertNil(r.distanceM)
        XCTAssertTrue(r.painFlag)
        XCTAssertEqual(r.status, .completed)
        XCTAssertNil(r.source, "followers see it like any workout done in the app")
        XCTAssertEqual(r.blockResults?.map(\.durationS), [1790])
    }

    func testEndingEarlyIsPartDone() {
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var plan = WorkoutPlan(session: session(day))
        plan.parts = ["Run 1", "Row"]
        plan.steps = WorkoutPlan.steps(for: [
            .init(label: "Run 1", exerciseId: "run", distanceM: 1000),
            .init(label: "Row", exerciseId: "row", distanceM: 1000)], raceLike: true)
        var c = WorkoutClock(plan: plan, now: t0)
        c.advance(now: t0 + 300)
        XCTAssertEqual(c.fill(ofPart: 0, at: t0 + 300), 1)
        c.advance(now: t0 + 320)
        c.finish(now: t0 + 400, completed: false)
        XCTAssertEqual(c.partsDone, 1)
        XCTAssertEqual(WatchWorkout(id: UUID(), accountId: account, clock: c, rpe: 6, hurt: false).request.status, .partial)
    }

    func testClockText() {
        XCTAssertEqual(WorkoutClock.text(244.99), "4:05")
        XCTAssertEqual(WorkoutClock.text(3729), "1:02:09")
        XCTAssertEqual(WorkoutClock.text(-1), "0:00")
    }

    func testHeartRateInPlainWords() {
        XCTAssertEqual(Effort.word(heartRate: 100, max: 190), "Very easy")
        XCTAssertEqual(Effort.word(heartRate: 145, max: 190), "Moderate")
        XCTAssertEqual(Effort.word(heartRate: 160, max: 190), "Hard")
        XCTAssertEqual(Effort.word(heartRate: 180, max: 190), "All out")
    }
}
