import XCTest
@testable import HyroxCore

final class SamplePlanTests: XCTestCase {
    func testSamplePlanIsConsistent() {
        let plan = SamplePlan.racer()
        XCTAssertEqual(plan.thisWeek.count, 7)
        XCTAssertEqual(plan.currentPhase?.name, "Build")
        XCTAssertLessThan(plan.goalSeconds, plan.predictedSeconds)
        XCTAssertEqual(plan.predictedTrend.last, plan.predictedSeconds)
        XCTAssertEqual(plan.weekAdherence, 1, "Mon and Tue are done, today not yet due")
    }

    func testEverySampleTrainingDayHasExercises() {
        for session in SamplePlan.racer().thisWeek where session.kind != .rest {
            XCTAssertFalse(session.blocks.isEmpty, session.id)
        }
    }

    func testDaysToRace() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let plan = SamplePlan.racer(now: now)
        XCTAssertEqual(plan.daysToRace(from: now), 52)
    }

    func testRaceTimeFormat() {
        XCTAssertEqual(RaceTime.format(85 * 60), "1:25:00")
        XCTAssertEqual(RaceTime.format(5320), "1:28:40")
        XCTAssertEqual(RaceTime.format(-5), "0:00:00")
    }
}
