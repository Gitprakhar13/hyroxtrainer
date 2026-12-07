import XCTest
@testable import HyroxCore

final class RemindersTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func day(_ iso: String) -> LocalDay { LocalDay(iso: iso)! }

    private func time(_ iso: String, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(bySettingHour: hour, minute: minute, second: 0, of: day(iso).date(calendar: cal))!
    }

    /// Mon 2026-11-30 run, Tue rest, Wed strength 60 min, Sun 12-06 stations.
    private func input(done: Set<String> = [], skipped: Set<String> = [], race: LocalDay? = nil) -> ReminderInput {
        let rows: [(String, TrainingKind, String, Int)] = [
            ("2026-11-30", .run, "Easy run", 30),
            ("2026-12-01", .rest, "Rest", 0),
            ("2026-12-02", .strength, "Strength", 60),
            ("2026-12-06", .stations, "Station practice", 35),
        ]
        let sessions = rows.map { r in
            ReminderSession(day: day(r.0), kind: r.1, title: r.2, minutes: r.3, isDone: done.contains(r.0),
                            isSkipped: skipped.contains(r.0), weekNumber: 1)
        }
        return ReminderInput(sessions: sessions, totalWeeks: 12, planEnd: day("2027-02-20"), raceDate: race, targetSeconds: 5400)
    }

    private func plan(_ input: ReminderInput, _ settings: ReminderSettings = ReminderSettings(),
                      now: Date? = nil) -> [ReminderNote] {
        Reminders.plan(input, settings: settings, now: now ?? time("2026-11-29", 12), calendar: cal)
    }

    func testTrainingDaysGetThePlanAtThePickedTime() {
        let notes = plan(input())
        let monday = notes.first { $0.id == "reminder.2026-11-30" }
        XCTAssertEqual(monday?.kind, .planForToday)
        XCTAssertEqual(monday?.fireAt, time("2026-11-30", 8))
        XCTAssertTrue(monday?.body.hasPrefix("Today: Easy run (30 minutes).") ?? false)
        XCTAssertFalse(monday?.body.contains("30 minutes of it") ?? true, "short sessions don't need the squeeze-in line")
    }

    func testLongSessionsSayEvenThirtyMinutesCounts() {
        let wed = plan(input(done: ["2026-11-30"])).first { $0.id == "reminder.2026-12-02" }
        XCTAssertTrue(wed?.body.contains("Even 30 minutes of it counts") ?? false)
    }

    func testAMissedSessionGetsACheckInTheNextDay() {
        let tue = plan(input()).first { $0.id == "reminder.2026-12-01" }
        XCTAssertEqual(tue?.kind, .checkIn)
        XCTAssertTrue(tue?.body.contains("Yesterday's session (Easy run) didn't get logged") ?? false)
    }

    func testLoggingCancelsTheCheckIn() {
        XCTAssertNil(plan(input(done: ["2026-11-30"])).first { $0.id == "reminder.2026-12-01" })
    }

    func testASkippedSessionIsNotMissed() {
        XCTAssertNil(plan(input(skipped: ["2026-11-30"])).first { $0.id == "reminder.2026-12-01" })
    }

    func testAMissFoldsIntoTheNextTrainingDay() {
        // Tue rest done nothing; Wed's note follows Tuesday (rest), so no miss.
        // Move the run to Tuesday to make Wednesday the day after a miss.
        var i = input()
        i.sessions[0].day = day("2026-12-01")
        i.sessions[1].day = day("2026-11-30")
        let wed = plan(i).first { $0.id == "reminder.2026-12-02" }
        XCTAssertEqual(wed?.kind, .planForToday)
        XCTAssertTrue(wed?.body.contains("Yesterday's session didn't get logged. No stress, today is a fresh start.") ?? false)
    }

    func testWarmUpDaysAreEasyAndNeverMissed() {
        var i = input()
        i.sessions.insert(ReminderSession(day: day("2026-11-28"), kind: .recovery, title: "Warm-up: easy walk and stretch",
                                          minutes: 25, weekNumber: 1, isWarmUp: true), at: 0)
        i.sessions.insert(ReminderSession(day: day("2026-11-29"), kind: .recovery, title: "Warm-up: mobility and stretching",
                                          minutes: 20, weekNumber: 1, isWarmUp: true), at: 1)
        let notes = plan(i, now: time("2026-11-29", 6))
        let sun = notes.first { $0.id == "reminder.2026-11-29" }
        XCTAssertEqual(sun?.title, "Warm-up day")
        XCTAssertTrue(sun?.body.hasPrefix("Today: Mobility and stretching (20 minutes).") ?? false)
        XCTAssertFalse(sun?.body.contains("logged") ?? true, "a skipped warm-up is never a missed session")
        let mon = notes.first { $0.id == "reminder.2026-11-30" }
        XCTAssertFalse(mon?.body.contains("logged") ?? true)
    }

    func testNothingBeforeThePlanStarts() {
        XCTAssertNil(plan(input()).first { $0.id == "reminder.2026-11-29" }, "Sunday before week 1 gets no weekly note")
    }

    func testAtMostOneReminderADay() {
        let notes = plan(input())
        XCTAssertEqual(Set(notes.map(\.id)).count, notes.count)
    }

    func testSundayWithASessionCarriesTheWeekInsteadOfASecondNote() {
        let sun = plan(input(done: ["2026-11-30", "2026-12-02"]), now: time("2026-11-30", 7)).first { $0.id == "reminder.2026-12-06" }
        XCTAssertEqual(sun?.kind, .planForToday)
        XCTAssertTrue(sun?.body.contains("Last one of the week: 2 of 3 done so far.") ?? false)
    }

    func testRestSundayGetsTheWeeklyNoteAtSixPM() {
        var i = input(done: ["2026-11-30", "2026-12-02"])
        i.sessions.removeLast()
        let sun = plan(i, now: time("2026-11-30", 7)).first { $0.id == "reminder.2026-12-06" }
        XCTAssertEqual(sun?.kind, .weekly)
        XCTAssertEqual(sun?.fireAt, time("2026-12-06", 18))
        XCTAssertTrue(sun?.body.hasPrefix("All 2 sessions done this week.") ?? false)
    }

    func testCountdownNamesTheGoalTime() {
        let mon = plan(input(race: day("2027-01-15"))).first { $0.id == "reminder.2026-11-30" }
        XCTAssertTrue(mon?.body.contains("46 days to race day and your 1:30:00 goal.") ?? false)
    }

    func testRaceDayAndNothingAfter() {
        let notes = Reminders.plan(input(race: day("2026-11-30")), settings: ReminderSettings(), now: time("2026-11-29", 12), calendar: cal)
        XCTAssertEqual(notes.map(\.kind), [.raceDay])
    }

    func testAnyPickedTimeIsKeptEvenEarlyMorning() {
        let early = ReminderSettings(hour: 5, minute: 30)
        XCTAssertEqual(early.clamped, early)
        let mon = plan(input(), early).first { $0.id == "reminder.2026-11-30" }
        XCTAssertEqual(mon?.fireAt, time("2026-11-30", 5, 30))
        let late = ReminderSettings(hour: 22, minute: 15)
        XCTAssertEqual(late.clamped, late)
        let bad = ReminderSettings(hour: 25, minute: 0).clamped
        XCTAssertEqual([bad.hour, bad.minute], [23, 59])
    }

    func testAPassedTimeIsNotSentAgain() {
        let notes = plan(input(), now: time("2026-11-30", 9))
        XCTAssertNil(notes.first { $0.id == "reminder.2026-11-30" })
    }

    func testOffAndSwitchesOff() {
        XCTAssertTrue(plan(input(), ReminderSettings(isOn: false)).isEmpty)
        let none = ReminderSettings(planForToday: false, missedCheckIn: false, weeklyNote: false)
        XCTAssertTrue(plan(input(), none).isEmpty)
    }
}
