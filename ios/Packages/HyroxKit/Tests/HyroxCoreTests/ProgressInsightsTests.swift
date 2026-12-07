import Foundation
import XCTest
@testable import HyroxCore

/// Progress B + C: verdicts, the three lines, station practice and the streak.
final class ProgressInsightsTests: XCTestCase {
    let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    private func day(_ iso: String) -> LocalDay { LocalDay(iso: iso)! }

    private func block(_ label: String, _ exercise: String? = nil) -> PlanBlock {
        PlanBlock(id: UUID(), position: 1, exerciseId: exercise, label: label, sets: nil, reps: nil, distanceM: nil,
                  durationS: nil, loadKg: nil, targetPaceSKm: nil, targetRpe: nil, notes: nil)
    }

    private func session(_ on: LocalDay, _ kind: TrainingKind, _ title: String, blocks: [PlanBlock] = []) -> PlannedSession {
        PlannedSession(id: UUID(), scheduledOn: on, type: kind.rawValue, kind: kind, title: title,
                       targetMinutes: 40, targetRpe: nil, isKey: false, source: "generated", status: .planned,
                       rationale: nil, blocks: blocks)
    }

    /// Four base weeks from Monday 30 Nov 2026. Mon run, Tue strength, Wed
    /// stations (SkiErg and row, then sled pull and wall balls in week 3),
    /// Thu run/walk, Sat run, Sun rest.
    private lazy var tree: PlanTree = {
        let start = day("2026-11-30")
        let weeks: [PlanWeek] = (0..<4).map { w in
            let mon = start.adding(days: 7 * w, calendar: utc)
            let stations = w == 2 ? [block("Sled pull", "sled_pull"), block("Wall balls", "wall_balls")]
                                  : [block("SkiErg", "skierg"), block("Row 500 m")]
            return PlanWeek(id: UUID(), number: w + 1, startDate: mon, plannedLoad: 0, isDeload: false, sessions: [
                session(mon, .run, "Easy run"),
                session(mon.adding(days: 1, calendar: utc), .strength, "Full body", blocks: [block("Bent-over row"), block("Push press")]),
                session(mon.adding(days: 2, calendar: utc), .stations, "Station skills", blocks: stations),
                session(mon.adding(days: 3, calendar: utc), .run, "Run/walk intervals"),
                session(mon.adding(days: 5, calendar: utc), .run, "Long easy run"),
                session(mon.adding(days: 6, calendar: utc), .rest, "Rest"),
            ])
        }
        return PlanTree(
            id: UUID(), name: "Beginner Hyrox", tier: "finisher", status: .active, startDate: start,
            endDate: start.adding(days: 27, calendar: utc), currentVersion: 1, generator: "template",
            goal: Goal(raceDate: day("2027-05-01"), format: "singles", division: "open", weightClass: "men",
                       type: "finish", targetSeconds: nil),
            targets: nil, prediction: nil,
            phases: [PlanPhase(id: UUID(), position: 1, type: "base", firstWeek: 1, lastWeek: 4, focus: nil, weeks: weeks)]
        )
    }()

    private func log(_ session: PlannedSession) -> WorkoutLog {
        WorkoutLog(id: UUID(), planId: tree.id, sessionId: session.id,
                   completedAt: session.scheduledOn.date(calendar: utc).addingTimeInterval(12 * 3600),
                   status: .completed, kind: session.kind.rawValue, durationMinutes: 40, rpe: nil, painFlag: false,
                   notes: nil, load: 0)
    }

    /// Week 1, Thursday: Monday's run and Wednesday's stations done, Tuesday missed.
    private var logs: [WorkoutLog] {
        let week = tree.weeks[0].sessions
        return [log(week[0]), log(week[2])]
    }

    private func fitness(easy: [Double] = [1, 2, 6, 10, 1], rhr: [Double] = [67, 68, 67, 67]) -> FitnessSnapshot {
        var f = FitnessSnapshot()
        let monday = day("2026-11-30").date(calendar: utc)
        f.runZones = [.init(weekStart: monday, minutes: easy)]
        f.restingHeartRate = rhr.enumerated().map { i, v in
            .init(date: monday.addingTimeInterval(Double(i - rhr.count + 1) * 7 * 86_400), value: v)
        }
        f.hrv = [40, 41, 39, 40].enumerated().map { i, v in .init(date: monday.addingTimeInterval(Double(i) * 86_400), value: v) }
        f.maxHeartRate = 190
        return f
    }

    private func insights(_ fitness: FitnessSnapshot?, today: String = "2026-12-03") -> ProgressInsights {
        let summary = ProgressSummary.make(plan: tree, logs: logs, today: day(today), calendar: utc)
        return ProgressInsights.make(summary: summary, plan: tree, logs: logs, fitness: fitness, today: day(today), calendar: utc)
    }

    func testPillarsGiveAVerdictEach() {
        let i = insights(fitness())
        XCTAssertEqual(i.pillars.map(\.title), ["Showing up", "Engine", "Stations"])
        XCTAssertEqual(i.pillars[0].verdict, "1 session to catch up", "Tuesday was missed; Thursday is still today")
        XCTAssertEqual(i.pillars[1].verdict, "Too much hard work")
        XCTAssertEqual(i.pillars[1].tone, .watch)
        XCTAssertEqual(i.pillars[2].verdict, "2 of 8 practised")
        XCTAssertEqual(i.headline, "Building your base")
        XCTAssertEqual(i.headlineDetail, "On course, with one thing to fix.")
    }

    func testThreeLinesSayWhatIsWorkingWhatToWatchAndWhatIsNext() {
        let i = insights(fitness())
        XCTAssertEqual(i.lines.map(\.kind), [.working, .watch, .next])
        XCTAssertEqual(i.lines[0].text, "2 of 5 sessions done this week.")
        XCTAssertEqual(i.lines[1].text, "Your runs are too hard. Only 15% was easy.")
        XCTAssertEqual(i.lines[2].text, "Today's run/walk intervals, heart rate under 133.")
        XCTAssertEqual(i.easyCaption, "Gap to close: about 65 points.")
    }

    func testEasyRunsInTheTargetZoneAreWorking() {
        let i = insights(fitness(easy: [8, 9, 2, 1, 0]))
        XCTAssertEqual(i.pillars[1].verdict, "Easy runs, just right")
        XCTAssertTrue(i.lines.contains { $0.kind == .working && $0.text.hasPrefix("Your runs are mostly easy") }
                      || i.lines.first?.text == "2 of 5 sessions done this week.")
        XCTAssertFalse(i.lines.contains { $0.kind == .watch })
        XCTAssertEqual(i.lines.last?.text, "Today's run/walk intervals.", "no heart rate cap when runs are easy")
    }

    func testRisingRestingHeartRateIsAWatch() {
        let i = insights(fitness(rhr: [60, 60, 61, 67]))
        XCTAssertEqual(i.fitnessVerdict, "Up 7 beats a minute")
        XCTAssertEqual(i.fitnessTone, .watch)
        XCTAssertEqual(i.lines.first { $0.kind == .watch }?.text, "Resting heart rate is up 7 beats a minute. Sleep well and keep today easy.")
        XCTAssertEqual(i.extraSignals.first, "Heart rate variability 40 ms, normal for you")
    }

    func testWithoutHealthTheCardsAskForIt() {
        let i = insights(nil)
        XCTAssertEqual(i.pillars[1].verdict, "Connect Apple Health")
        XCTAssertEqual(i.easyCaption, "Connect Apple Health to see how easy your runs are.")
        XCTAssertNil(i.fitnessVerdict)
        XCTAssertEqual(i.lines.last?.text, "Today's run/walk intervals.")
    }

    func testStationPracticeCountsLoggedSessionsAndNamesWhatComesNext() {
        let i = insights(fitness())
        XCTAssertEqual(i.practice.map(\.sessions), [1, 0, 0, 0, 1, 0, 0, 0], "a bent-over row is not the rowing station")
        XCTAssertEqual(i.practiceCaption, "You've practised SkiErg and Rowing. Sled pull and Wall balls show up next, in week 3.")
    }

    func testStreakBarsAndWords() {
        let i = insights(fitness())
        XCTAssertEqual(i.bars.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(i.bars[0].done, 2)
        XCTAssertEqual(i.bars[0].planned, 5)
        XCTAssertTrue(i.bars[0].isCurrent)
        XCTAssertTrue(i.bars[1].isFuture)
        XCTAssertEqual(i.streakTitle, "Week 1 in progress")
        XCTAssertEqual(i.streakCaption, "Finish 4 of 5 sessions this week to start your streak. 4 weeks in a row earns a badge.")
    }

    func testStationsFromExerciseIdsOrLabels() {
        let s = session(day("2026-12-01"), .stations, "Mixed", blocks: [
            block("Sled push 4 x 15 m"), block("Farmers carry"), block("Bent-over row"), block("Row"),
        ])
        XCTAssertEqual(ProgressInsights.stations(in: s), [1, 4, 5])
    }

    func testSampleHasEveryCard() {
        let s = ProgressSummary.sample(.racer(), today: day("2026-11-26"), calendar: utc)
        let i = ProgressInsights.sample(s)
        XCTAssertEqual(i.pillars.count, 3)
        XCTAssertEqual(i.lines.count, 3)
        XCTAssertFalse(i.easyWeeks.isEmpty)
        XCTAssertFalse(i.bars.isEmpty)
    }
}
