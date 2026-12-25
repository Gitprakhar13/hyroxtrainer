import XCTest
@testable import HyroxCore

final class MotivationTests: XCTestCase {
    private func context(_ kind: TrainingKind = .run, today: Bool = true, past: Bool = false, done: Bool = false,
                         doneCount: Int = 0, due: Int = 5, days: Int? = 40, lighter: Bool = false) -> Motivation.Context {
        Motivation.Context(kind: kind, isToday: today, isPast: past, isDone: done, doneThisWeek: doneCount,
                           dueThisWeek: due, weekNumber: 3, totalWeeks: 12, isLighterWeek: lighter, daysToRace: days)
    }

    func testAFullWeekIsCelebrated() {
        XCTAssertTrue(Motivation.line(context(done: true, doneCount: 5, due: 5)).contains("Every session this week"))
    }

    func testPartOfASessionIsNotCalledDoneOrMissed() {
        var c = context(today: false, past: true, doneCount: 5, due: 5)
        c.isPartial = true
        XCTAssertTrue(Motivation.line(c).contains("part of it"))
    }

    func testAMissedDayIsForgiving() {
        XCTAssertTrue(Motivation.line(context(today: false, past: true)).contains("No stress"))
    }

    func testRaceWeekCountsDown() {
        XCTAssertTrue(Motivation.line(context(days: 3)).hasPrefix("3 days to go"))
        XCTAssertTrue(Motivation.line(context(days: 0)).hasPrefix("Race day"))
    }

    func testRestAndLighterWeeks() {
        XCTAssertTrue(Motivation.line(context(.rest)).lowercased().contains("rest") || Motivation.line(context(.rest)).contains("Recharge"))
        XCTAssertTrue(Motivation.line(context(lighter: true)).contains("lighter week"))
    }

    func testTheSameDayReadsTheSame() {
        XCTAssertEqual(Motivation.line(context(.strength)), Motivation.line(context(.strength)))
    }
}
