import XCTest
@testable import AppFeature
@testable import HyroxCore

/// Any day's workout can be started and logged, whichever day it's planned for.
@MainActor
final class StartAnyDayTests: XCTestCase {
    private let monday = LocalDay(iso: "2026-11-30")!

    private func log(_ session: PlannedSession, _ status: LogStatus = .completed, at: Date) -> WorkoutLog {
        WorkoutLog(id: UUID(), planId: nil, sessionId: session.id, completedAt: at, status: status, kind: "run",
                   durationMinutes: 45, rpe: 4, painFlag: false, notes: nil, load: 180)
    }

    /// A week with a session on Monday, a skipped one on Tuesday, one on
    /// Thursday and a rest day on Friday.
    private func makeApp() async -> (AppModel, FakeAPI, [PlannedSession]) {
        let api = FakeAPI()
        let first = api.draft.weeks[0].sessions[0]
        func copy(_ days: Int, status: SessionStatus = .planned, kind: TrainingKind = .run) -> PlannedSession {
            var s = first
            s.id = UUID()
            s.scheduledOn = monday.adding(days: days)
            s.status = status
            s.kind = kind
            return s
        }
        let sessions = [first, copy(1, status: .skipped), copy(3), copy(4, kind: .rest)]
        api.draft.phases[0].weeks[0].sessions = sessions
        api.activePlanId = api.draft.id
        let app = AppModel.preview(api: api)
        await app.plans.refresh(day: monday.adding(days: 2))
        return (app, api, sessions)
    }

    private func days(_ app: AppModel) -> [DaySession] {
        let plan = app.plans.activePlan!
        return WeekDays.live(plan, week: plan.weeks[0], today: monday.adding(days: 2), app: app).flatMap(\.sessions)
    }

    func testMissedSkippedAndUpcomingWorkoutsCanAllBeStartedAndLogged() async {
        let (app, _, _) = await makeApp()
        let rows = days(app)
        XCTAssertEqual(rows.map(\.canStart), [true, true, true, false], "everything but the rest day")
        XCTAssertEqual(rows.map(\.canLog), [true, true, true, false])
        XCTAssertEqual(rows.map(\.startTitle), Array(repeating: "Start Workout", count: 4))
    }

    func testAWorkoutDoneInAnotherWeekStaysDone() async {
        let (app, api, sessions) = await makeApp()
        // Thursday's session, done two weeks early.
        let early = monday.adding(days: -11).date().addingTimeInterval(9 * 3600)
        api.serverLogs = [log(sessions[2], at: early)]
        await app.plans.refreshHistory(until: monday.adding(days: 2))
        XCTAssertTrue(app.plans.isLogged(sessions[2].id))
        let row = days(app)[2]
        XCTAssertTrue(row.isDone)
        XCTAssertTrue(row.canStart)
        XCTAssertFalse(row.canLog)
        XCTAssertEqual(row.startTitle, "Do It Again")
    }

    func testAPartialRepeatDoesNotUndoADoneWorkout() async {
        let (app, api, sessions) = await makeApp()
        let noon = monday.date().addingTimeInterval(12 * 3600)
        api.serverLogs = [log(sessions[0], .partial, at: noon + 7200), log(sessions[0], at: noon)]
        await app.plans.refreshHistory(until: monday.adding(days: 2))
        XCTAssertEqual(app.plans.log(of: sessions[0].id)?.status, .completed)
        XCTAssertTrue(days(app)[0].isDone)
    }

    func testDoingASkippedWorkoutPutsItBackInThePlan() async {
        let (app, api, sessions) = await makeApp()
        _ = await app.plans.log(CreateLogRequest(sessionId: sessions[0].id, status: .completed, durationMinutes: 45, rpe: 4))
        XCTAssertTrue(api.patches.isEmpty, "a planned one is left as it is")
        _ = await app.plans.log(CreateLogRequest(sessionId: sessions[1].id, status: .completed, durationMinutes: 45, rpe: 4))
        XCTAssertEqual(api.patches, [SessionPatch(status: .planned)])
    }

    func testAnotherDaysWorkoutDoneTodayIsNotTakenForTodays() async {
        let (app, api, sessions) = await makeApp()
        let thursday = monday.adding(days: 3)
        // On Thursday the timer ran Monday's run; an Apple Watch recorded it too.
        let start = thursday.date().addingTimeInterval(9 * 3600)
        api.serverLogs = [log(sessions[0], at: start + 2700)]
        await app.plans.refresh(day: thursday)
        let health = FakeHealth()
        health.workoutsToReturn = [HealthWorkout(start: start, end: start + 2700, kind: .run, id: "same-run")]
        let model = HealthModel(source: health, cache: .none, defaults: UserDefaults(suiteName: "any-day-\(UUID())")!)
        await model.connect()
        await model.logMatchedWorkouts(app.plans, today: thursday)
        XCTAssertEqual(health.workoutReads, 1)
        XCTAssertTrue(api.logKeys.isEmpty, "one workout, one log")
    }

    func testEveryDayOfTheSamplePlanStartsItsOwnWorkout() {
        let plan = SamplePlan.racer()
        for day in WeekDays.sample(plan) {
            for session in day.sessions {
                XCTAssertTrue(session.canStart)
                XCTAssertEqual(plan.workout(session.id)?.title, session.title)
            }
        }
    }
}
