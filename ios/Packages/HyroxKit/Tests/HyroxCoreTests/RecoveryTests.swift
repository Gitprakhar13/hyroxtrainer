import Foundation
import XCTest
@testable import HyroxCore

final class RecoveryTests: XCTestCase {
    private let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let today = LocalDay(iso: "2026-11-30")!

    private func day(_ back: Int) -> LocalDay { today.adding(days: -back, calendar: utc) }

    /// Steady mornings, the same as in the server's tests.
    private func nights(_ count: Int, hrv: Double = 60, rhr: Int = 50, sleep: Int = 450) -> [DailyMetrics] {
        (0..<count).map { DailyMetrics(date: day($0 + 1), restingHr: rhr + $0 % 2, hrvMs: hrv + Double($0 % 3), sleepMinutes: sleep) }
    }

    private func recovery(_ before: [DailyMetrics], hrv: Double? = nil, rhr: Int? = nil, sleep: Int? = nil,
                          feel: BodyFeel? = nil) -> Recovery? {
        FitnessMath.recovery(before + [DailyMetrics(date: today, restingHr: rhr, hrvMs: hrv, sleepMinutes: sleep)],
                             today: today, feel: feel, calendar: utc)
    }

    func testAllSignsNormal() {
        let r = recovery(nights(30), hrv: 60, rhr: 51, sleep: 440)!
        XCTAssertEqual(r.headline, "Recovered. Train as planned.")
        XCTAssertEqual(r.countLine, "3 of 3 body signs are normal for you")
        XCTAssertNil(r.reason)
    }

    func testOneSignOffIsNotALowDay() {
        for r in [recovery(nights(30), hrv: 40, rhr: 50, sleep: 450)!, recovery(nights(30), hrv: 60, rhr: 60, sleep: 450)!,
                  recovery(nights(30), hrv: 60, rhr: 50, sleep: 300)!] {
            XCTAssertFalse(r.isLow)
            XCTAssertEqual(r.off.count, 1)
            XCTAssertEqual(r.headline, "Mostly recovered. Train as planned.")
        }
    }

    func testTwoSignsOffIsALowDayAndSaysWhy() {
        let r = recovery(nights(30), hrv: 60, rhr: 60, sleep: 320)!
        XCTAssertTrue(r.isLow)
        XCTAssertEqual(r.countLine, "1 of 3 body signs is normal for you")
        XCTAssertEqual(r.reason, "Your resting heart rate is up and you slept 5 hours 20 minutes.")
    }

    func testFeelingWornOutCountsAsASign() {
        XCTAssertFalse(recovery(nights(30), hrv: 60, rhr: 50, sleep: 300)!.isLow)
        XCTAssertTrue(recovery(nights(30), hrv: 60, rhr: 50, sleep: 300, feel: .wornOut)!.isLow)
        XCTAssertEqual(recovery(nights(30), hrv: 60, rhr: 50, sleep: 450, feel: .fresh)!.countLine,
                       "4 of 4 body signs are normal for you")
    }

    func testTheRangeIsTheirOwn() {
        let swings = (1...30).map { DailyMetrics(date: day($0), restingHr: 50 + 8 * ($0 % 2), hrvMs: 40 + 40 * Double($0 % 2), sleepMinutes: 480) }
        XCTAssertTrue(recovery(swings, hrv: 45, rhr: 57)!.off.isEmpty)
        XCTAssertEqual(recovery(nights(30), hrv: 45, rhr: 57)!.off.map(\.kind), [.hrv, .restingHeartRate])
    }

    func testASlowDriftShowsInTheWeek() {
        let old = (7..<60).map { DailyMetrics(date: day($0), restingHr: 50, hrvMs: 60 + 10 * Double($0 % 3 - 1), sleepMinutes: 450) }
        let week = (1...6).map { DailyMetrics(date: day($0), restingHr: 50, hrvMs: 53, sleepMinutes: 450) }
        XCTAssertEqual(recovery(old + week, hrv: 53, rhr: 50, sleep: 450)!.off.map(\.kind), [.hrv])
        XCTAssertTrue(recovery(old, hrv: 53, rhr: 50, sleep: 450)!.off.isEmpty)
    }

    func testStillLearningBeforeFourteenNights() {
        let r = recovery(nights(13), hrv: 20, rhr: 70, sleep: 300)!
        XCTAssertFalse(r.isKnown)
        XCTAssertFalse(r.isLow)
        XCTAssertEqual(r.countLine, "13 of 14 nights so far")
        XCTAssertTrue(recovery(nights(14), hrv: 20, rhr: 70, sleep: 300)!.isLow)
    }

    func testNightsOlderThanSixtyDaysLeaveTheRange() {
        let old = (61..<90).map { DailyMetrics(date: day($0), restingHr: 70) }
        XCTAssertNil(FitnessMath.recovery(old, today: today, calendar: utc))
        XCTAssertFalse(recovery(old, rhr: 60)!.isKnown)
    }

    func testNoReadingThisMorning() {
        let r = FitnessMath.recovery(nights(30), today: today, calendar: utc)!
        XCTAssertEqual(r.headline, "No reading from last night")
        XCTAssertNil(FitnessMath.recovery([], today: today, calendar: utc))
    }

    // MARK: Sleep

    private func night(_ back: Int, bed: Double, minutes: Int) -> DailyMetrics {
        var d = DailyMetrics(date: day(back), sleepMinutes: minutes)
        let noon = day(back).date(calendar: utc).addingTimeInterval(-12 * 3600)
        d.sleepStart = noon.addingTimeInterval(bed * 60)
        d.sleepEnd = noon.addingTimeInterval((bed + Double(minutes)) * 60)
        return d
    }

    func testShortWeekSaysHowMuchEarlierToGoToBed() {
        // 23:00 bedtimes, 7 h 12 on average.
        let s = SleepSummary.make((0..<7).map { night($0, bed: 660, minutes: $0 % 2 == 0 ? 420 : 448) }, goal: 450, today: today, calendar: utc)
        XCTAssertEqual(s.averageMinutes, 432)
        XCTAssertEqual(s.headline, "Go to bed 20 minutes earlier this week")
        XCTAssertEqual(s.shortfallMinutes, 4 * 30 + 3 * 2)
        XCTAssertEqual(s.nightsOnGoal, 0)
        XCTAssertEqual(s.bedtimeSpread, 0)
        XCTAssertEqual(s.nights.first?.asleep, 660)
    }

    func testEnoughSleepAtAnUnsteadyHour() {
        let s = SleepSummary.make((0..<7).map { night($0, bed: $0 == 3 ? 780 : 660, minutes: 470) }, goal: 450, today: today, calendar: utc)
        XCTAssertEqual(s.bedtimeSpread, 120)
        XCTAssertEqual(s.headline, "Keep a steadier bedtime this week")
        XCTAssertEqual(SleepSummary.make([], goal: 450, today: today, calendar: utc).headline, "Learning how you sleep")
    }
}

final class TrainingLoadTests: XCTestCase {
    private let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let today = LocalDay(iso: "2026-12-24")! // a Thursday

    private func log(_ day: String, _ minutes: Int, _ effort: Int?, session: UUID? = nil, status: LogStatus = .completed) -> WorkoutLog {
        WorkoutLog(id: UUID(), planId: nil, sessionId: session, completedAt: LocalDay(iso: day)!.date(calendar: utc).addingTimeInterval(12 * 3600),
                   status: status, kind: "run", durationMinutes: minutes, rpe: effort, painFlag: false, notes: nil, load: 0, source: nil, followersSee: nil)
    }

    private func plan(_ sessions: [PlannedSession], deload: Bool = false) -> PlanTree {
        let monday = LocalDay(iso: "2026-12-21")!
        let week = PlanWeek(id: UUID(), number: 1, startDate: monday, plannedLoad: 0, isDeload: deload, sessions: sessions)
        return PlanTree(id: UUID(), name: "Race plan", tier: "racer", status: .active, startDate: monday, endDate: monday.adding(days: 6),
                        currentVersion: 1, generator: "template", goal: nil, targets: nil, prediction: nil,
                        phases: [PlanPhase(id: UUID(), position: 1, type: "base", firstWeek: 1, lastWeek: 1, focus: nil, weeks: [week])])
    }

    private func session(_ day: String, _ minutes: Int, _ effort: Int?) -> PlannedSession {
        PlannedSession(id: UUID(), scheduledOn: LocalDay(iso: day)!, type: "easy_run", kind: .run, title: "Easy run", targetMinutes: minutes,
                       targetRpe: effort, isKey: false, source: "generated", status: .planned, rationale: nil, blocks: [])
    }

    /// 1,000 points in each of the four weeks before.
    private var month: [WorkoutLog] {
        ["2026-11-24", "2026-12-01", "2026-12-08", "2026-12-15"].map { log($0, 200, 5) }
    }

    func testPointsAreMinutesTimesEffortAgainstTheUsualRange() {
        let done = session("2026-12-22", 45, 8), next = session("2026-12-26", 60, 4), missed = session("2026-12-21", 40, 4)
        let load = TrainingLoad.make(plan: plan([done, next, missed]), logs: month + [log("2026-12-22", 90, 8, session: done.id)],
                                     today: today, calendar: utc)
        XCTAssertEqual(load.weeks.count, 8)
        XCTAssertEqual(load.points, 720)
        XCTAssertEqual(load.planned, 960, "a missed session doesn't count as still to come")
        XCTAssertEqual(load.usual, 800...1200)
        XCTAssertEqual(load.verdict, .usual)
        XCTAssertEqual(load.workouts.map(\.detail), ["90 minutes × hard effort (8\u{00A0}of\u{00A0}10)"])
    }

    func testBiggerLighterAndPlannedLight() {
        XCTAssertEqual(TrainingLoad.make(plan: nil, logs: month + [log("2026-12-22", 300, 5)], today: today, calendar: utc).verdict, .bigger)
        let light = [session("2026-12-26", 60, 4)]
        XCTAssertEqual(TrainingLoad.make(plan: plan(light), logs: month, today: today, calendar: utc).headline, "A lighter week than usual")
        XCTAssertEqual(TrainingLoad.make(plan: plan(light, deload: true), logs: month, today: today, calendar: utc).headline,
                       "A lighter week, as planned")
    }

    func testNoRangeBeforeThreeFullWeeks() {
        let load = TrainingLoad.make(plan: nil, logs: [log("2026-12-08", 200, 5), log("2026-12-15", 200, 5)], today: today, calendar: utc)
        XCTAssertNil(load.usual)
        XCTAssertEqual(load.verdict, .learning)
        XCTAssertFalse(load.isEmpty)
        XCTAssertTrue(TrainingLoad.make(plan: nil, logs: [], today: today, calendar: utc).isEmpty)
    }

    func testHeartRateStandsInWhenNobodyRatedIt() {
        func zones(_ log: WorkoutLog, _ zone: Int) -> WorkoutZones {
            var minutes = Array(repeating: 0.0, count: 5)
            minutes[zone - 1] = Double(log.durationMinutes!)
            return WorkoutZones(start: log.completedAt.addingTimeInterval(-3600), end: log.completedAt, minutes: minutes)
        }
        // Rated effort is twice the zone for this person.
        let rated = [log("2026-12-08", 60, 4), log("2026-12-10", 60, 6), log("2026-12-15", 60, 8)]
        let unrated = log("2026-12-22", 50, nil)
        let zoned = [zones(rated[0], 2), zones(rated[1], 3), zones(rated[2], 4), zones(unrated, 4)]
        let load = TrainingLoad.make(plan: nil, logs: rated + [unrated], zones: zoned, today: today, calendar: utc)
        XCTAssertEqual(load.workouts.first?.effort, 8)
        XCTAssertEqual(load.workouts.first?.source, .heartRate)
        // Too few rated ones to compare: a middling effort, said out loud.
        let few = TrainingLoad.make(plan: nil, logs: [rated[0], unrated], zones: zoned, today: today, calendar: utc)
        XCTAssertEqual(few.workouts.first?.detail, "50 minutes × moderate effort (5\u{00A0}of\u{00A0}10), as planned")
    }

    func testSkippedWorkoutsDontCount() {
        XCTAssertTrue(TrainingLoad.make(plan: nil, logs: [log("2026-12-22", 50, 5, status: .skipped)], today: today, calendar: utc).isEmpty)
    }
}
