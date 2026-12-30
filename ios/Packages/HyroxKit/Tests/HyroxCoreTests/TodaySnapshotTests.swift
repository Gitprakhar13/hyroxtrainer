import XCTest
@testable import HyroxCore

final class TodaySnapshotTests: XCTestCase {
    private func line(done: Int = 0, planned: Int = 4, today: Int = 1, missed: [String] = [], first: Bool = false, low: Bool = false,
                      race: Int? = 40) -> String? {
        TodayLine.line(.init(done: done, planned: planned, today: today, missed: missed, isFirst: first, isLow: low, daysToRace: race))
    }

    func testTheLineSaysWhatTodayMeansForTheWeek() {
        XCTAssertEqual(line(done: 2), "Two done this week. Today makes three.")
        XCTAssertEqual(line(done: 3), "Three done this week. Today finishes it.")
        XCTAssertEqual(line(), "First workout of the week.")
        XCTAssertEqual(line(first: true), "First workout. Start lighter than you think.")
        XCTAssertNil(line(done: 3, today: 0), "the top already says today is done or a rest day")
    }

    func testAMissedDayIsNeverAReproach() {
        XCTAssertEqual(line(done: 1, missed: ["Wednesday"]), "Do today's first. Wednesday's can wait.")
        XCTAssertEqual(line(missed: ["Monday", "Wednesday"]), "Do today's first. The others can wait.")
    }

    func testABadNightAndTheRaceComeFirst() {
        XCTAssertEqual(line(done: 2, missed: ["Monday"], low: true), "Two done this week. Go by feel today.")
        XCTAssertEqual(line(low: true), "Go by feel today.")
        XCTAssertEqual(line(done: 2, low: true, race: 1), "1 day to your race. Stay fresh.")
        XCTAssertEqual(line(race: 0), "Race day. Go enjoy it.")
        XCTAssertEqual(line(done: 2, race: -3), "Two done this week. Today makes three.", "a past race says nothing")
    }

    func testSignsSitInsideTheirNormalRangeOrOutsideIt() {
        let r = Recovery(date: LocalDay(iso: "2026-12-25")!, signs: [
            .init(kind: .hrv, state: .normal, value: 45, low: 40, high: 60),
            .init(kind: .restingHeartRate, state: .off, value: 70, low: 48, high: 54),
            .init(kind: .sleep, state: .off, value: 340, low: 330),
            .init(kind: .feel, state: .normal),
        ])
        let at = Dictionary(uniqueKeysWithValues: r.marks.map { ($0.id, $0) })
        XCTAssertEqual(at[.hrv]!.position, 0.35, accuracy: 0.001)
        XCTAssertEqual(at[.feel]!.position, 0.5, accuracy: 0.001)
        XCTAssertGreaterThan(at[.restingHeartRate]!.position, 0.8)
        XCTAssertLessThanOrEqual(at[.restingHeartRate]!.position, 1)
        XCTAssertLessThan(at[.sleep]!.position, 0.2, "too short is off, also when it is usual")
        XCTAssertNil(r.nightsLearned)
    }

    func testNoDotHidesAnother() {
        let off = Recovery(date: LocalDay(iso: "2026-12-25")!, signs: [
            .init(kind: .hrv, state: .off, value: 10, low: 40, high: 60),
            .init(kind: .restingHeartRate, state: .off, value: 90, low: 48, high: 54),
            .init(kind: .sleep, state: .off, value: 60, low: 420),
            .init(kind: .feel, state: .off),
        ]).marks.map(\.position).sorted()
        XCTAssertEqual(off.count, 4)
        for (a, b) in zip(off, off.dropFirst()) { XCTAssertGreaterThan(b - a, 0.05) }
        XCTAssertEqual(off.filter { $0 < 0.2 }.count, 3)
        XCTAssertGreaterThanOrEqual(off[0], 0)

        let same = Recovery(date: LocalDay(iso: "2026-12-25")!, signs: [
            .init(kind: .hrv, state: .normal, value: 50, low: 40, high: 60),
            .init(kind: .feel, state: .normal),
        ]).marks.map(\.position)
        XCTAssertEqual(abs(same[0] - same[1]), 0.08, accuracy: 0.001)
    }

    func testTheFinishBarFillsTowardTheGoal() {
        XCTAssertEqual(FitnessMath.finishFraction(predicted: 5100, goal: 5100), 1)
        XCTAssertEqual(FitnessMath.finishFraction(predicted: 4900, goal: 5100), 1)
        XCTAssertEqual(FitnessMath.finishFraction(predicted: 5530, goal: 5100), 0.663, accuracy: 0.001)
        XCTAssertEqual(FitnessMath.finishFraction(predicted: 9000, goal: 5100), 0)
    }
}
