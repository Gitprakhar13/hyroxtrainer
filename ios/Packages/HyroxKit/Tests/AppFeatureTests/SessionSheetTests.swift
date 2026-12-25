import XCTest
import DesignSystem
@testable import AppFeature
@testable import HyroxCore

@MainActor
final class SessionSheetTests: XCTestCase {
    func testMoveOptionsAreTheNextFreeDaysAndNoteWhenTheyFall() {
        let plan = FakeAPI().draft // one easy run on Mon 30 Nov, plan ends Sun 6 Dec
        let session = plan.weeks[0].sessions[0]
        let options = SessionSheetModel.moveOptions(for: session, plan: plan, today: LocalDay(iso: "2026-11-30")!)
        XCTAssertEqual(options.map(\.day.iso), ["2026-12-01", "2026-12-02", "2026-12-03"])
        XCTAssertEqual(options.first?.note, "after rest")
    }

    func testMoveOptionsNeverLeaveTheSessionsWeek() {
        var plan = FakeAPI().draft // one week, Mon 30 Nov to Sun 6 Dec
        plan.phases[0].weeks[0].sessions[0].scheduledOn = LocalDay(iso: "2026-12-05")! // Saturday
        let session = plan.weeks[0].sessions[0]
        let options = SessionSheetModel.moveOptions(for: session, plan: plan, today: LocalDay(iso: "2026-12-03")!)
        // Every free day from today on, in order.
        XCTAssertEqual(options.map(\.day.iso), ["2026-12-03", "2026-12-04", "2026-12-06"])
        XCTAssertFalse(options.contains { $0.note == "next week" })
        let sunday = SessionSheetModel.moveOptions(for: session, plan: plan, today: LocalDay(iso: "2026-12-06")!)
        XCTAssertEqual(sunday.map(\.day.iso), ["2026-12-06"])
    }

    func testDayBadgeCountsTheWeeksTrainingSessions() {
        var week = FakeAPI().draft.weeks[0] // Mon 30 Nov to Sun 6 Dec
        let base = week.sessions[0]
        func session(_ iso: String, status: SessionStatus = .planned, kind: TrainingKind? = nil) -> PlannedSession {
            var s = base
            s.id = UUID()
            s.scheduledOn = LocalDay(iso: iso)!
            s.status = status
            if let kind { s.kind = kind }
            return s
        }
        let warmup = session("2026-11-28")
        let thu = session("2026-12-03")
        let tue = session("2026-12-01")
        let skipped = session("2026-12-04", status: .skipped)
        let rest = session("2026-12-06", kind: .rest)
        week.sessions = [warmup, thu, base, tue, skipped, rest]
        XCTAssertEqual(PlannedSessionRow.dayBadge(warmup, in: week), "Warm-up")
        XCTAssertEqual(PlannedSessionRow.dayBadge(base, in: week), "Day 1 of 3")
        XCTAssertEqual(PlannedSessionRow.dayBadge(tue, in: week), "Day 2 of 3")
        XCTAssertEqual(PlannedSessionRow.dayBadge(thu, in: week), "Day 3 of 3")
        XCTAssertNil(PlannedSessionRow.dayBadge(skipped, in: week))
        XCTAssertNil(PlannedSessionRow.dayBadge(rest, in: week))
    }

    func testBlockAmountsReadLikeTheDesign() {
        func block(sets: Int? = nil, reps: Int? = nil, m: Int? = nil, s: Int? = nil, kg: Double? = nil) -> PlanBlock {
            PlanBlock(id: UUID(), position: 1, exerciseId: "x", label: "X", sets: sets, reps: reps, distanceM: m,
                      durationS: s, loadKg: kg, targetPaceSKm: nil, targetRpe: nil, notes: nil)
        }
        XCTAssertEqual(SessionSheetModel.amount(block(sets: 4, m: 50)), "4 rounds of 50 m")
        XCTAssertEqual(SessionSheetModel.amount(block(sets: 3, reps: 10)), "3 sets of 10 reps")
        XCTAssertEqual(SessionSheetModel.amount(block(m: 8000)), "8 km")
        XCTAssertEqual(SessionSheetModel.target(block(kg: 24)), "24 kg")
    }

    func testDayCardListsEveryStepInPlanOrder() {
        var session = FakeAPI().draft.weeks[0].sessions[0]
        func block(_ pos: Int, _ label: String, sets: Int? = nil, s: Int? = nil, pace: Int? = nil, rpe: Int? = nil,
                   notes: String? = nil) -> PlanBlock {
            PlanBlock(id: UUID(), position: pos, exerciseId: nil, label: label, sets: sets, reps: nil, distanceM: nil,
                      durationS: s, loadKg: nil, targetPaceSKm: pace, targetRpe: rpe, notes: notes)
        }
        session.blocks = (1...6).reversed().map { block($0, "Part \($0)") }
            + [block(0, "Jog", sets: 8, s: 60, rpe: 4, notes: "Walk 90 s after each jog")]
        let steps = DayStep.steps(for: session)
        XCTAssertEqual(steps.count, 7, "nothing is cut off at four")
        XCTAssertEqual(steps.map(\.name), ["Jog"] + (1...6).map { "Part \($0)" })
        XCTAssertEqual(steps[0].amount, "8 rounds of 1 minute")
        XCTAssertEqual(steps[0].target, "Easy effort (4 of 10)")
        XCTAssertEqual(steps[0].rest, "walk 90 seconds", "the rest is on the numbers line")
        XCTAssertNil(steps[0].notes, "and not said twice")
        XCTAssertEqual(steps[0].metrics.map(\.value), ["8", "1", "Easy"])
        XCTAssertEqual(steps[0].metrics.map(\.caption), ["rounds", "minute each round", "effort 4 of 10"])
        // A pace-only block shows the pace once, not as its amount too.
        session.blocks = [block(1, "Tempo", pace: 330)]
        XCTAssertEqual(DayStep.steps(for: session).first?.amount, "")
        XCTAssertEqual(DayStep.steps(for: session).first?.target, "5:30 per km")
    }

    func testExerciseRowsKeepEveryNumberOnOneShortLine() {
        let squat = PlanBlock(id: UUID(), position: 1, exerciseId: "back_squat", label: "Back squat", sets: 4, reps: 8, distanceM: nil,
                              durationS: nil, loadKg: 40, targetPaceSKm: nil, targetRpe: nil, notes: nil)
        XCTAssertEqual(StepMetric.metrics(for: squat).map { "\($0.value) \($0.unit ?? $0.caption)".trimmingCharacters(in: .whitespaces) },
                       ["4 sets", "8 reps", "40 kg"])
    }

    func testTodaysHeaderCountsDownInPlainWords() {
        XCTAssertEqual(TodayHeader.line(weekday: "Thursday", week: 3, of: 12, daysToRace: 87), "Thursday · week 3 of 12 · 87 days to race")
        XCTAssertEqual(TodayHeader.line(weekday: "Friday", week: 12, of: 12, daysToRace: 1), "Friday · week 12 of 12 · 1 day to race")
        XCTAssertEqual(TodayHeader.line(weekday: "Saturday", week: nil, of: 12, daysToRace: 0), "Saturday · race day")
        XCTAssertEqual(TodayHeader.line(weekday: "Monday", week: 1, of: 8, daysToRace: nil), "Monday · week 1 of 8")
    }

    func testPlanRowsSayWhatMattersInOneLine() {
        func session(_ status: String?, steps: Int = 0) -> DaySession {
            let step = DayStep(id: "a", name: "Run", amount: "")
            return DaySession(id: "s", title: "Easy run", kind: .run, minutes: 30, chips: [], status: status, canStart: false,
                              canLog: false, steps: Array(repeating: step, count: steps))
        }
        XCTAssertEqual(session(nil, steps: 5).summary, "30 minutes · 5 exercises")
        XCTAssertEqual(session("Done").summary, "30 minutes · done")
        XCTAssertEqual(session("Done · 28 minutes").summary, "Done · 28 minutes")
        XCTAssertEqual(session("Skipped").summary, "Skipped")
        XCTAssertTrue(session("Done · 28 minutes").isDone)
        XCTAssertFalse(session("Part of it · 3 minutes").isDone, "part of a session gets no tick")
    }

    func testEveryMoveHasItsOwnFigure() {
        for id in MoveLibrary.entries.keys { XCTAssertTrue(MoveFigure.exists(for: id), id) }
        for move in PrepMove.all { XCTAssertTrue(MoveFigure.exists(for: move.id), move.id) }
    }

    private func steps(_ blocks: [PlanBlock], kind: TrainingKind = .strength) -> [DayStep] { DayStep.steps(blocks, kind: kind) }

    private func planBlock(_ pos: Int, _ label: String, _ exercise: String? = nil, sets: Int? = nil, reps: Int? = nil, m: Int? = nil,
                           s: Int? = nil, kg: Double? = nil, rpe: Int? = nil, notes: String? = nil) -> PlanBlock {
        PlanBlock(id: UUID(), position: pos, exerciseId: exercise, label: label, sets: sets, reps: reps, distanceM: m,
                  durationS: s, loadKg: kg, targetPaceSKm: nil, targetRpe: rpe, notes: notes)
    }

    func testWarmUpAndCoolDownAreOneRowEachAroundTheExercises() {
        let day = steps([planBlock(1, "Dynamic warm-up", "mobility", s: 300), planBlock(2, "Goblet squat", "goblet_squat", sets: 3, reps: 10),
                         planBlock(3, "Dead bug", "dead_bug", sets: 3, reps: 10), planBlock(4, "Cool-down stretching", s: 300)])
        XCTAssertEqual(DayStep.folded(day), [day[0].id, day[3].id])
        XCTAssertEqual(RowAmount(day[0], folded: true).text, "5 minutes, \(day[0].moves.count) moves")
        XCTAssertTrue(day[0].moveNames.hasPrefix("March on the spot, leg swings"), day[0].moveNames)
        // A day of stretching is the work itself, so every move is shown.
        let stretching = steps([planBlock(1, "Glute bridge", "mobility", sets: 2, reps: 12),
                                planBlock(2, "Hip flexor stretch", "mobility", sets: 2, s: 45)], kind: .recovery)
        XCTAssertEqual(DayStep.folded(stretching), [])
    }

    func testAmountsSayTheDoseFirst() {
        func amount(_ block: PlanBlock, _ kind: TrainingKind = .strength) -> [String] {
            let a = RowAmount(steps([block], kind: kind)[0])
            return [a.main, a.more]
        }
        XCTAssertEqual(amount(planBlock(1, "Back squat", "back_squat", sets: 4, reps: 8, kg: 40, rpe: 7)), ["8 reps", ", 4 sets · 40 kg"])
        XCTAssertEqual(amount(planBlock(1, "Sled push", "sled_push", sets: 4, m: 25)), ["25 m", ", 4 rounds"])
        XCTAssertEqual(amount(planBlock(1, "Farmers carry", "farmers_carry", sets: 3)), ["3 rounds", ""])
        XCTAssertEqual(amount(planBlock(1, "Warm-up walk", s: 300, rpe: 2), .run), ["5 minutes", ", very easy effort"])
        XCTAssertEqual(amount(planBlock(1, "Jog", "run", sets: 8, s: 60, rpe: 4, notes: "Walk 90 s after each jog"), .run),
                       ["1 minute jog, 90 seconds walk", ", 8 rounds, easy effort"])
        XCTAssertEqual(amount(planBlock(1, "Easy effort", rpe: 4)), ["Easy effort", ""])
    }

    func testRestIsSaidOnceAndWalksHaveAWalkingFigure() {
        let squat = steps([planBlock(1, "Back squat", "back_squat", sets: 4, reps: 8, notes: "Rest 90 s between sets")])[0]
        XCTAssertEqual(squat.stillRest, "Rest 90 seconds")
        XCTAssertNil(squat.activeRest)
        func figure(_ name: String, _ exercise: String?) -> String? { steps([planBlock(1, name, exercise, s: 300)], kind: .run)[0].figureID }
        XCTAssertEqual(figure("Brisk walk to warm up", nil), "slow_walk")
        XCTAssertEqual(figure("Brisk walk", "run"), "slow_walk")
        XCTAssertEqual(figure("Jog and walk", "run"), "run")
        XCTAssertEqual(figure("Walking lunge", "walking_lunge"), "walking_lunge")
        XCTAssertNil(figure("Side crunches", nil))
        XCTAssertTrue(MoveFigure.exists(for: "slow_walk"))
    }
}

final class FakeHealth: HealthSource, @unchecked Sendable {
    var workoutsToReturn: [HealthWorkout] = []
    var isAvailable: Bool { true }
    /// How many reads of each kind the model made.
    var snapshotReads = 0, workoutReads = 0, effortReads = 0, dailyReads = 0
    func requestAccess() async throws {}
    func snapshot(weeks: Int) async throws -> FitnessSnapshot { snapshotReads += 1; return FitnessSnapshot() }
    func workouts(from: Date, to: Date) async throws -> [HealthWorkout] {
        workoutReads += 1
        return workoutsToReturn.map { var w = $0; w.effort = nil; return w }
    }
    func effort(for workout: HealthWorkout) async -> Int? {
        effortReads += 1
        return workoutsToReturn.first { $0.id == workout.id }?.effort
    }
    var dailyToReturn: [DailyMetrics] = []
    func dailyMetrics(days: Int) async throws -> [DailyMetrics] { dailyReads += 1; return dailyToReturn }
}

/// A clock the tests move forward.
final class TestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_796_000_000)
    func advance(minutes: Double) { now += minutes * 60 }
}

@MainActor
final class HealthModelTests: XCTestCase {
    func testAWatchRunLogsTheMatchingPlannedSession() async {
        let api = FakeAPI()
        let plans = PlanStore(api: api, cache: .none)
        api.activePlanId = api.draft.id
        await plans.refresh()
        let day = LocalDay(iso: "2026-11-30")!
        let start = day.date().addingTimeInterval(7 * 3600)
        let health = FakeHealth()
        health.workoutsToReturn = [HealthWorkout(start: start, end: start.addingTimeInterval(40 * 60), kind: .run)]
        let defaults = UserDefaults(suiteName: "health-test-\(UUID())")!
        let model = HealthModel(source: health, cache: .none, defaults: defaults)
        await model.connect()
        await model.logMatchedWorkouts(plans, today: day.adding(days: 1))
        XCTAssertEqual(api.logKeys.count, 1)
    }

    func testExtraWatchWorkoutsAreLoggedOnceWithAppleEffortAsRPE() async {
        let api = FakeAPI()
        let plans = PlanStore(api: api, cache: .none)
        api.activePlanId = api.draft.id
        await plans.refresh()
        let day = LocalDay(iso: "2026-11-30")!
        let morning = day.date().addingTimeInterval(7 * 3600)
        let evening = day.date().addingTimeInterval(18 * 3600)
        let health = FakeHealth()
        health.workoutsToReturn = [
            HealthWorkout(start: morning, end: morning.addingTimeInterval(40 * 60), kind: .run, id: "run-1", effort: 5),
            HealthWorkout(start: evening, end: evening.addingTimeInterval(30 * 60), kind: .strength, id: "lift-1", effort: 8),
        ]
        let model = HealthModel(source: health, cache: .none, defaults: UserDefaults(suiteName: "health-test-\(UUID())")!)
        await model.connect()
        await model.logMatchedWorkouts(plans, today: day.adding(days: 1))
        // The run matches the planned easy run; the lift is extra training.
        XCTAssertEqual(api.logKeys, ["hk-run-1", "hk-lift-1"])
        XCTAssertEqual(api.loggedRequests.map(\.rpe), [5, 8])
        XCTAssertEqual(api.loggedRequests.map(\.sessionId).map { $0 == nil }, [false, true])
    }

    func testTrendsAreReadAtMostEverySixHours() async {
        let health = FakeHealth()
        let clock = TestClock()
        let model = HealthModel(source: health, cache: .none, defaults: UserDefaults(suiteName: "health-test-\(UUID())")!,
                                now: { clock.now })
        await model.connect()
        XCTAssertEqual(health.snapshotReads, 1)
        clock.advance(minutes: 60)
        await model.refresh()
        XCTAssertEqual(health.snapshotReads, 1, "an hour later the cached trends are used")
        clock.advance(minutes: 1)
        await model.refresh(force: true)
        XCTAssertEqual(health.snapshotReads, 2, "a pull to refresh reads again after 5 minutes")
        clock.advance(minutes: 2)
        await model.refresh(force: true)
        XCTAssertEqual(health.snapshotReads, 2, "but not twice within 5 minutes")
        clock.advance(minutes: 6 * 60)
        await model.refresh()
        XCTAssertEqual(health.snapshotReads, 3)
    }

    func testWorkoutsAreCheckedEveryFifteenMinutesAndHandledOnce() async {
        let api = FakeAPI()
        let plans = PlanStore(api: api, cache: .none)
        api.activePlanId = api.draft.id
        await plans.refresh()
        let day = LocalDay(iso: "2026-11-30")!
        let morning = day.date().addingTimeInterval(7 * 3600)
        let health = FakeHealth()
        health.workoutsToReturn = [HealthWorkout(start: morning, end: morning.addingTimeInterval(40 * 60), kind: .run, id: "run-1", effort: 5)]
        let clock = TestClock()
        let model = HealthModel(source: health, cache: .none, defaults: UserDefaults(suiteName: "health-test-\(UUID())")!,
                                now: { clock.now })
        await model.connect()
        await model.logMatchedWorkouts(plans, today: day.adding(days: 1))
        XCTAssertEqual(health.workoutReads, 1)
        XCTAssertEqual(health.effortReads, 1)
        clock.advance(minutes: 5)
        await model.logMatchedWorkouts(plans, today: day.adding(days: 1))
        XCTAssertEqual(health.workoutReads, 1, "checked 5 minutes ago")
        clock.advance(minutes: 15)
        await model.logMatchedWorkouts(plans, today: day.adding(days: 1))
        XCTAssertEqual(health.workoutReads, 2)
        XCTAssertEqual(health.effortReads, 1, "the run was already logged: no second effort read")
        XCTAssertEqual(api.logKeys, ["hk-run-1"])
    }

    func testDailySummaryIsReadOnceAnHour() async {
        let health = FakeHealth()
        let clock = TestClock()
        let model = HealthModel(source: health, cache: .none, defaults: UserDefaults(suiteName: "health-test-\(UUID())")!,
                                now: { clock.now })
        await model.connect()
        _ = await model.dailyMetrics(days: 35)
        _ = await model.dailyMetrics(days: 60)
        XCTAssertEqual(health.dailyReads, 1)
        clock.advance(minutes: 61)
        _ = await model.dailyMetrics(days: 35)
        XCTAssertEqual(health.dailyReads, 2)
    }

    func testNotConnectedDoesNothing() async {
        let api = FakeAPI()
        let plans = PlanStore(api: api, cache: .none)
        let model = HealthModel(source: FakeHealth(), cache: .none, defaults: UserDefaults(suiteName: "health-test-\(UUID())")!)
        XCTAssertEqual(model.state, .notConnected)
        await model.logMatchedWorkouts(plans)
        XCTAssertTrue(api.logKeys.isEmpty)
    }
}
