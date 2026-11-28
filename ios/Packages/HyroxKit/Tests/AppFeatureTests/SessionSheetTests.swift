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
        // Sunday first (later in the week), then the earlier free days from today on.
        XCTAssertEqual(options.map(\.day.iso), ["2026-12-06", "2026-12-03", "2026-12-04"])
        XCTAssertFalse(options.contains { $0.note == "next week" })
        let sunday = SessionSheetModel.moveOptions(for: session, plan: plan, today: LocalDay(iso: "2026-12-06")!)
        XCTAssertEqual(sunday.map(\.day.iso), ["2026-12-06"])
    }

    func testBlockAmountsReadLikeTheDesign() {
        func block(sets: Int? = nil, reps: Int? = nil, m: Int? = nil, s: Int? = nil, kg: Double? = nil) -> PlanBlock {
            PlanBlock(id: UUID(), position: 1, exerciseId: "x", label: "X", sets: sets, reps: reps, distanceM: m,
                      durationS: s, loadKg: kg, targetPaceSKm: nil, targetRpe: nil, notes: nil)
        }
        XCTAssertEqual(SessionSheetModel.amount(block(sets: 4, m: 50)), "4 × 50 m")
        XCTAssertEqual(SessionSheetModel.amount(block(sets: 3, reps: 10)), "3 × 10 reps")
        XCTAssertEqual(SessionSheetModel.amount(block(m: 8000)), "8 km")
        XCTAssertEqual(SessionSheetModel.target(block(kg: 24)), "24 kg")
    }

    func testEveryStationHasAFigure() {
        for id in ["skierg", "sled_push", "sled_pull", "burpee_broad_jump", "row", "farmers_carry", "sandbag_lunges", "wall_balls", "run"] {
            XCTAssertNotNil(MoveFigure.Move(exerciseID: id), id)
        }
    }
}

final class FakeHealth: HealthSource, @unchecked Sendable {
    var workoutsToReturn: [HealthWorkout] = []
    var isAvailable: Bool { true }
    func requestAccess() async throws {}
    func snapshot(weeks: Int) async throws -> FitnessSnapshot { FitnessSnapshot() }
    func workouts(from: Date, to: Date) async throws -> [HealthWorkout] { workoutsToReturn }
    var dailyToReturn: [DailyMetrics] = []
    func dailyMetrics(days: Int) async throws -> [DailyMetrics] { dailyToReturn }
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

    func testNotConnectedDoesNothing() async {
        let api = FakeAPI()
        let plans = PlanStore(api: api, cache: .none)
        let model = HealthModel(source: FakeHealth(), cache: .none, defaults: UserDefaults(suiteName: "health-test-\(UUID())")!)
        XCTAssertEqual(model.state, .notConnected)
        await model.logMatchedWorkouts(plans)
        XCTAssertTrue(api.logKeys.isEmpty)
    }
}
