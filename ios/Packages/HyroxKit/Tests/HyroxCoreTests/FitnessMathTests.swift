import XCTest
@testable import HyroxCore

final class FitnessMathTests: XCTestCase {
    let cal = Calendar.mondayFirst
    func day(_ d: Int, _ h: Int = 8) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))! }

    func testZonesUseFractionsOfMaxHeartRate() {
        XCTAssertNil(FitnessMath.zone(for: 90, max: 190))
        XCTAssertEqual(FitnessMath.zone(for: 120, max: 190), 2)
        XCTAssertEqual(FitnessMath.zone(for: 175, max: 190), 5)
        XCTAssertEqual(FitnessMath.maxHeartRate(age: 30), 190)
        XCTAssertEqual(FitnessMath.maxHeartRate(age: nil), 190)
    }

    func testWeeklyAveragesGroupByMondayWeeks() {
        // Nov 16 and 17 2026 are Mon and Tue; Nov 23 is the next Monday.
        let points = FitnessMath.weekly([(day(16), 50), (day(17), 52), (day(23), 55)], calendar: cal)
        XCTAssertEqual(points.map(\.value), [51, 55])
        XCTAssertEqual(FitnessMath.change(points), 4)
    }

    func testZoneMinutesCountUntilTheNextSampleCappedAtAMinute() {
        let start = day(16)
        let samples = [(start, 140.0), (start.addingTimeInterval(30), 140), (start.addingTimeInterval(600), 175)]
        let weeks = FitnessMath.zoneWeeks(samples, maxHR: 190, calendar: cal)
        XCTAssertEqual(weeks.count, 1)
        XCTAssertEqual(weeks[0].minutes[2], 1.5, accuracy: 0.01) // 30 s + capped 60 s in zone 3
        XCTAssertGreaterThan(weeks[0].minutes[4], 0)
    }

    func testPaceAtHeartRateFallsWhenTheSameEffortGoesFaster() {
        let slow = HealthWorkout(start: day(16), end: day(16).addingTimeInterval(30 * 60), kind: .run, distanceMeters: 5000, averageHeartRate: 150)
        let fast = HealthWorkout(start: day(23), end: day(23).addingTimeInterval(30 * 60), kind: .run, distanceMeters: 5500, averageHeartRate: 150)
        let points = FitnessMath.paceAtHeartRate([slow, fast], referenceHR: 150, calendar: cal)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].value, 360, accuracy: 0.5) // 6:00 /km
        XCTAssertLessThan(points[1].value, points[0].value)
    }

    func testMatchNeedsSameKindDayAndHalfTheTime() {
        let run = HealthWorkout(start: day(16), end: day(16).addingTimeInterval(25 * 60), kind: .run)
        let lift = HealthWorkout(start: day(16, 18), end: day(16, 19), kind: .strength)
        let monday = LocalDay(day(16), calendar: cal)
        XCTAssertEqual(FitnessMath.match(kind: .run, targetMinutes: 45, on: monday, in: [run, lift], calendar: cal), run)
        XCTAssertNil(FitnessMath.match(kind: .run, targetMinutes: 60, on: monday, in: [run], calendar: cal))
        XCTAssertNil(FitnessMath.match(kind: .stations, targetMinutes: 30, on: monday, in: [run, lift], calendar: cal))
    }
}
