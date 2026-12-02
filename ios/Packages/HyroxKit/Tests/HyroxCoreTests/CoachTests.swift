import Foundation
import XCTest
@testable import HyroxCore

final class CoachTests: XCTestCase {
    let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testSleepCountsOnTheMorningAndMergesOverlaps() {
        let byDay = FitnessMath.sleepMinutes([
            (date("2026-11-29T23:00:00Z"), date("2026-11-30T03:00:00Z")),
            (date("2026-11-30T02:00:00Z"), date("2026-11-30T06:30:00Z")), // Watch and phone overlap
        ], calendar: utc)
        XCTAssertEqual(byDay[LocalDay(iso: "2026-11-30")!], 450)
        XCTAssertEqual(byDay.count, 1)
    }

    func testDailyReduce() {
        let samples = [(date("2026-11-30T08:00:00Z"), 40.0), (date("2026-11-30T20:00:00Z"), 60.0)]
        let day = LocalDay(iso: "2026-11-30")!
        XCTAssertEqual(FitnessMath.daily(samples, .mean, calendar: utc)[day], 50)
        XCTAssertEqual(FitnessMath.daily(samples, .sum, calendar: utc)[day], 100)
        XCTAssertEqual(FitnessMath.daily(samples, .last, calendar: utc)[day], 60)
    }

    func testDailyMetricsDropsOutOfRangeValuesAndEmptyDays() {
        let a = LocalDay(iso: "2026-11-29")!, b = LocalDay(iso: "2026-11-30")!
        let out = FitnessMath.dailyMetrics(restingHR: [a: 200, b: 51.6], hrv: [b: 62.34], sleep: [:],
                                          vo2Max: [b: 48.25], activeEnergy: [b: 640.4])
        XCTAssertEqual(out.map(\.date), [b])
        XCTAssertEqual(out[0].restingHr, 52)
        XCTAssertEqual(out[0].hrvMs, 62.3)
        XCTAssertEqual(out[0].activeEnergyKcal, 640)
    }

    func testUploadEncodesTheContractKeys() throws {
        let body = DailyMetricsUpload(days: [DailyMetrics(date: LocalDay(iso: "2026-11-30")!, restingHr: 52, hrvMs: 61.5,
                                                         sleepMinutes: 430, vo2max: 48.2, activeEnergyKcal: 650)])
        let json = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(body)) as! [String: Any]
        let day = (json["days"] as! [[String: Any]])[0]
        XCTAssertEqual(Set(day.keys), ["date", "resting_hr", "hrv_ms", "sleep_minutes", "vo2max", "active_energy_kcal", "sources"])
        XCTAssertEqual(day["date"] as? String, "2026-11-30")
    }

    func testDecodesSuggestionAndTodayReadiness() throws {
        let json = """
        {"date":"2026-11-30","plan":null,"week":null,"sessions":[],"next_session":null,"logs":[],
         "readiness":{"date":"2026-11-30","status":"amber","hrv_vs_baseline_pct":-12.5,"resting_hr_vs_baseline_bpm":3},
         "suggestion":{"id":"6f1c2b0e-7f3a-4c1d-9b2a-1e2f3a4b5c6d","plan_id":null,"rule_id":"S1","group":"safety","scope":"today",
           "title":"Swap today's intervals for an easy run","reason":"HRV is 12% below your normal.",
           "evidence":{"hrv":-12.5},"change":{"op":"swap"},
           "affects":{"from":"2026-11-30","to":null,"sessions":1},"status":"pending",
           "created_at":"2026-11-30T06:00:00Z","expires_at":"2026-11-30T23:59:59Z"}}
        """
        let today = try CoreAPIClient.decoder.decode(Today.self, from: Data(json.utf8))
        XCTAssertEqual(today.readiness?.status, .amber)
        XCTAssertEqual(today.suggestion?.ruleId, "S1")
        XCTAssertEqual(today.suggestion?.affectsLine, "Changes today's session")
    }

    func testRebuildWithoutASessionCountSaysYourPlan() {
        let from = LocalDay(iso: "2026-11-30")!
        var s = Suggestion(ruleId: "AI-0", group: .adherence, scope: .program, title: "Fewer training days", reason: "",
                           affects: .init(from: from, sessions: 0))
        XCTAssertEqual(s.affectsLine?.hasPrefix("Rebuilds your plan from "), true)
        XCTAssertFalse(s.affectsLine?.contains("0 sessions") ?? true)
        s.affects?.sessions = 12
        XCTAssertEqual(s.affectsLine?.hasPrefix("Rebuilds 12 sessions from "), true)
    }

    func testOlderServersWithoutCoachFieldsStillDecode() throws {
        let json = #"{"date":"2026-11-30","plan":null,"week":null,"sessions":[],"next_session":null,"logs":[]}"#
        let today = try CoreAPIClient.decoder.decode(Today.self, from: Data(json.utf8))
        XCTAssertNil(today.readiness)
        XCTAssertNil(today.suggestion)
    }

    func testReadinessMatchesTheServerRule() {
        let today = LocalDay(iso: "2026-11-30")!
        let base = (2...8).map { DailyMetrics(date: today.adding(days: -$0, calendar: utc), restingHr: 50, hrvMs: 60) }
        func status(yesterday: DailyMetrics, hrv: Double, rhr: Int) -> Readiness.Status? {
            FitnessMath.readiness(base + [yesterday, DailyMetrics(date: today, restingHr: rhr, hrvMs: hrv)],
                                  today: today, calendar: utc)?.status
        }
        let normal = DailyMetrics(date: today.adding(days: -1, calendar: utc), restingHr: 50, hrvMs: 60)
        let low = DailyMetrics(date: today.adding(days: -1, calendar: utc), restingHr: 50, hrvMs: 48)
        XCTAssertEqual(status(yesterday: normal, hrv: 55, rhr: 52), .green)
        XCTAssertEqual(status(yesterday: normal, hrv: 50, rhr: 50), .amber, "HRV down 15% or more")
        XCTAssertEqual(status(yesterday: normal, hrv: 60, rhr: 57), .amber, "resting HR up 7")
        XCTAssertEqual(status(yesterday: low, hrv: 48, rhr: 50), .red, "low two days running")
        XCTAssertNil(FitnessMath.readiness(Array(base.prefix(2)) + [DailyMetrics(date: today, hrvMs: 40)], today: today, calendar: utc),
                     "needs 3 days of baseline")
    }

    func testUnknownOrGoalSuggestionLabelsStillDecode() throws {
        func decode(_ group: String, _ scope: String = "week", _ status: String = "pending") throws -> Suggestion {
            let json = """
            {"id":"6f1c2b0e-7f3a-4c1d-9b2a-1e2f3a4b5c6d","plan_id":null,"rule_id":"AI-1","group":"\(group)","scope":"\(scope)",
             "title":"Keep the long run","reason":"Your race is 6 weeks out.","affects":null,"status":"\(status)",
             "created_at":"2026-11-30T06:00:00Z","expires_at":null}
            """
            return try CoreAPIClient.decoder.decode(Suggestion.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decode("goal").group, .goal, "the AI coach writes goal suggestions")
        XCTAssertEqual(try decode("something_new").group, .progress)
        XCTAssertEqual(try decode("safety", "month").scope, .week)
        XCTAssertEqual(try decode("safety", "today", "archived").status, .expired)
    }

    func testShortSleepIsALowRecoveryDay() {
        let today = LocalDay(iso: "2026-11-30")!
        let base = (1...8).map { DailyMetrics(date: today.adding(days: -$0, calendar: utc), restingHr: 50, hrvMs: 60, sleepMinutes: 450) }
        let short = FitnessMath.readiness(base + [DailyMetrics(date: today, restingHr: 50, hrvMs: 60, sleepMinutes: 300)],
                                          today: today, calendar: utc)
        XCTAssertEqual(short?.status, .amber)
        // Sleep alone (no Watch) is enough for a reading.
        let onlySleep = [DailyMetrics(date: today.adding(days: -1, calendar: utc), sleepMinutes: 320),
                         DailyMetrics(date: today, sleepMinutes: 330)]
        XCTAssertEqual(FitnessMath.readiness(onlySleep, today: today, calendar: utc)?.status, .red)
    }

    func testUnplannedWorkoutsSkipMatchedLoggedAndShortOnes() {
        let start = date("2026-11-30T07:00:00Z")
        func w(_ minutesFromStart: Double, _ length: Double, _ kind: HealthWorkout.Kind = .run) -> HealthWorkout {
            let s = start.addingTimeInterval(minutesFromStart * 60)
            return HealthWorkout(start: s, end: s.addingTimeInterval(length * 60), kind: kind, id: "\(minutesFromStart)")
        }
        let matched = w(0, 40)
        let alreadyLogged = w(300, 30, .strength)        // logged in the app at its end
        let short = w(600, 5)
        let other = w(700, 30, .other)
        let extra = w(900, 25, .stations)
        let out = FitnessMath.unplanned([matched, alreadyLogged, short, other, extra], matched: [matched],
                                        loggedAt: [alreadyLogged.end.addingTimeInterval(120)])
        XCTAssertEqual(out, [extra])
    }

    func testEffortScoreOutsideOneToTenIsDropped() {
        XCTAssertEqual(HealthWorkout(start: .now, end: .now, kind: .run, effort: 7).effort, 7)
        XCTAssertNil(HealthWorkout(start: .now, end: .now, kind: .run, effort: 0).effort)
    }
}
