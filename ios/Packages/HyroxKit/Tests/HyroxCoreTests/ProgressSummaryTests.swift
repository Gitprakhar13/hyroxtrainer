import Foundation
import XCTest
@testable import HyroxCore

final class ProgressSummaryTests: XCTestCase {
    let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func day(_ iso: String) -> LocalDay { LocalDay(iso: iso)! }

    private func block(_ label: String) -> PlanBlock {
        PlanBlock(id: UUID(), position: 1, exerciseId: nil, label: label, sets: nil, reps: nil, distanceM: nil,
                  durationS: nil, loadKg: nil, targetPaceSKm: nil, targetRpe: nil, notes: nil)
    }

    private func session(_ on: LocalDay, _ kind: TrainingKind, blocks: [PlanBlock] = []) -> PlannedSession {
        PlannedSession(id: UUID(), scheduledOn: on, type: kind.rawValue, kind: kind, title: kind.rawValue,
                       targetMinutes: 45, targetRpe: nil, isKey: false, source: "generated", status: .planned,
                       rationale: nil, blocks: blocks)
    }

    /// Four weeks from Monday 2 Nov 2026: Mon run, Tue strength, Fri stations, Sun rest.
    /// Base is weeks 1 and 2, Build weeks 3 and 4.
    private func plan() -> PlanTree {
        let start = day("2026-11-02")
        let weeks: [PlanWeek] = (0..<4).map { w in
            let monday = start.adding(days: 7 * w, calendar: utc)
            return PlanWeek(id: UUID(), number: w + 1, startDate: monday, plannedLoad: 0, isDeload: false, sessions: [
                session(monday, .run),
                session(monday.adding(days: 1, calendar: utc), .strength, blocks: [block("Bench press")]),
                session(monday.adding(days: 4, calendar: utc), .stations, blocks: [block("Sled push"), block("Wall balls")]),
                session(monday.adding(days: 6, calendar: utc), .rest),
            ])
        }
        let phases = [
            PlanPhase(id: UUID(), position: 1, type: "base", firstWeek: 1, lastWeek: 2, focus: nil, weeks: Array(weeks[0..<2])),
            PlanPhase(id: UUID(), position: 2, type: "build", firstWeek: 3, lastWeek: 4, focus: nil, weeks: Array(weeks[2..<4])),
        ]
        let targets = Array(repeating: 300, count: 8)
        var predicted = targets
        predicted[0] = 290
        predicted[1] = 360   // sled push: 1:00 behind
        predicted[3] = 330   // burpees: 0:30 behind
        return PlanTree(
            id: UUID(), name: "Race plan", tier: "racer", status: .active, startDate: start,
            endDate: start.adding(days: 27, calendar: utc), currentVersion: 1, generator: "template",
            goal: Goal(raceDate: day("2026-12-20"), format: "singles", division: "open", weightClass: "open",
                       type: "time", targetSeconds: 5100),
            targets: SegmentTargets(runSeconds: [], stationSeconds: targets, roxzoneSeconds: 0, splitSource: "test"),
            prediction: Prediction(totalSeconds: 5320, runSeconds: [], stationSeconds: predicted, roxzoneSeconds: 0,
                                   gapSeconds: 220, stationGapSeconds: nil),
            phases: phases
        )
    }

    private func log(_ iso: String, _ kind: String, status: LogStatus = .completed) -> WorkoutLog {
        let date = ISO8601DateFormatter().date(from: "\(iso)T12:00:00Z")!
        return WorkoutLog(id: UUID(), planId: nil, sessionId: nil, completedAt: date, status: status, kind: kind,
                          durationMinutes: 45, rpe: nil, painFlag: false, notes: nil, load: 0)
    }

    /// Weeks 1 to 3 fully done, week 4 (this week) two of three so far.
    private var logs: [WorkoutLog] {
        ["2026-11-02", "2026-11-09", "2026-11-16", "2026-11-23"].flatMap { mon -> [WorkoutLog] in
            let m = day(mon)
            var out = [log(m.iso, "run"), log(m.adding(days: 1, calendar: utc).iso, "strength")]
            if mon != "2026-11-23" { out.append(log(m.adding(days: 4, calendar: utc).iso, "stations")) }
            return out
        } + [log("2026-11-24", "run", status: .skipped)]
    }

    private var summary: ProgressSummary {
        ProgressSummary.make(plan: plan(), logs: logs, today: day("2026-11-26"), calendar: utc)
    }

    func testCalendarIsTwelveMondayWeeksEndingThisWeek() {
        let s = summary
        XCTAssertEqual(s.weeks.count, 12)
        XCTAssertEqual(s.weeks.last?.start, day("2026-11-23"))
        XCTAssertEqual(s.weeks.last?.days, [.run, .strength, .none, .none, .future, .future, .future])
        XCTAssertEqual(s.weeks[s.weeks.count - 2].days[4], .stations)
        XCTAssertEqual(s.sessionsLogged, 11, "skipped workouts are not counted")
    }

    func testStreakCountsFinishedWeeksThatHitThreeQuartersOfThePlan() {
        let s = summary
        XCTAssertEqual(s.streakWeeks, 3)
        XCTAssertEqual(s.thisWeekDone, 2)
        XCTAssertEqual(s.thisWeekPlanned, 3, "rest days are not planned sessions")
        XCTAssertEqual(s.planWeek, 4)
        XCTAssertEqual(s.planWeeks, 4)
        XCTAssertEqual(s.weeksToRace, 4)
    }

    func testAMissedWeekBreaksTheStreak() {
        let missed = logs.filter { LocalDay($0.completedAt, calendar: utc) != day("2026-11-17") }
        let s = ProgressSummary.make(plan: plan(), logs: missed, today: day("2026-11-26"), calendar: utc)
        XCTAssertEqual(s.streakWeeks, 0, "week 3 had two of three, so nothing before it counts")
    }

    func testStationsFocusOnTheBiggestGapWithPlannedWork() {
        let s = summary
        XCTAssertTrue(s.hasStationData)
        XCTAssertEqual(s.stationsOnPace, 6)
        XCTAssertEqual(s.focus, 1)
        XCTAssertEqual(s.stations[1].gapSeconds, 60)
        XCTAssertEqual(s.support.map(\.label), ["Sled push"])
        XCTAssertEqual(s.support.first?.day, day("2026-11-27"))
    }

    func testGoalsAndBadges() {
        let s = summary
        XCTAssertEqual(s.goals.map(\.id), ["race", "station-1", "phase"])
        XCTAssertEqual(s.goals[1].title, "Sled push under 5:00")
        XCTAssertEqual(s.goals[1].detail, "6:00 now")
        XCTAssertEqual(s.goals[2].title, "Finish the Build phase")
        XCTAssertEqual(s.goals[2].detail, "5 of 6 sessions")
        let earned = Dictionary(uniqueKeysWithValues: s.badges.map { ($0.id, $0.earned) })
        XCTAssertEqual(earned["first"], true)
        XCTAssertEqual(earned["stations"], true)
        XCTAssertEqual(earned["streak"], false)
        XCTAssertEqual(earned["phase"], true)
        XCTAssertEqual(s.badges.first { $0.id == "phase" }?.title, "Base complete")
        XCTAssertEqual(earned["allStations"], false)
    }

    func testNoPlanOrPredictionStillShowsTheCalendar() {
        let s = ProgressSummary.make(plan: nil, logs: logs, today: day("2026-11-26"), calendar: utc)
        XCTAssertFalse(s.hasStationData)
        XCTAssertNil(s.focus)
        XCTAssertTrue(s.goals.isEmpty)
        XCTAssertEqual(s.thisWeekDone, 2)
        XCTAssertEqual(s.streakWeeks, 4, "without a plan, two workouts a week keeps the streak")
    }

    func testSampleHasEveryCard() {
        let s = ProgressSummary.sample(.racer(), today: day("2026-11-26"), calendar: utc)
        XCTAssertEqual(s.weeks.count, 12)
        XCTAssertTrue(s.hasStationData)
        XCTAssertNotNil(s.focus)
        XCTAssertFalse(s.goals.isEmpty)
        XCTAssertGreaterThan(s.streakWeeks, 0)
    }
}
