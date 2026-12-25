import XCTest
@testable import HyroxCore

final class PrepMoveTests: XCTestCase {
    func testEveryMoveSaysWhatToDoAndHowMuch() {
        for m in PrepMove.all {
            XCTAssertTrue((m.reps == nil) != (m.seconds == nil), "\(m.id): reps or seconds, not both")
            XCTAssertLessThanOrEqual(m.summary.count, PrepMove.summaryLimit, m.id)
            XCTAssertEqual(m.steps.count, 3, m.id)
            for step in m.steps { XCTAssertLessThanOrEqual(step.count, PrepMove.stepLimit, "\(m.id): \(step)") }
        }
    }

    func testIDsAreUniqueAndFound() {
        XCTAssertEqual(Set(PrepMove.all.map(\.id)).count, PrepMove.all.count)
        XCTAssertEqual(PrepMove.move("leg_swing")?.name, "Leg swings")
        XCTAssertNil(PrepMove.move("dumbbell"))
    }

    /// Whatever area the coach names, there is a move for it.
    func testEveryAreaHasAMove() {
        for area in PrepMove.Area.allCases {
            XCTAssertTrue(PrepMove.all.contains { $0.areas.contains(area) }, area.rawValue)
        }
    }
}
