import XCTest
@testable import AppFeature
@testable import HyroxCore

@MainActor
final class CoachModelTests: XCTestCase {
    private func setUp(_ api: FakeAPI, health: FakeHealth = FakeHealth()) async -> (CoachModel, PlanStore) {
        let plans = PlanStore(api: api, cache: .none)
        api.activePlanId = api.draft.id
        await plans.refresh()
        let defaults = UserDefaults(suiteName: "coach-test-\(UUID())")!
        let healthModel = HealthModel(source: health, cache: .none, defaults: defaults)
        await healthModel.connect()
        return (CoachModel(api: api, health: healthModel, plans: plans, defaults: defaults), plans)
    }

    private func days(_ count: Int, until today: LocalDay, hrv: Double = 60, rhr: Int = 50) -> [DailyMetrics] {
        (0..<count).map { i in DailyMetrics(date: today.adding(days: i - count + 1), restingHr: rhr, hrvMs: hrv, sleepMinutes: 420) }
    }

    func testNothingIsUploadedBeforeConsent() async {
        let api = FakeAPI()
        let health = FakeHealth()
        let today = LocalDay(iso: "2026-11-30")!
        health.dailyToReturn = days(10, until: today)
        let (coach, _) = await setUp(api, health: health)
        XCTAssertTrue(coach.canOffer)
        await coach.refresh(today: today)
        XCTAssertTrue(api.uploads.isEmpty)
    }

    func testAgreeingGrantsConsentAndUploadsOncePerDay() async {
        let api = FakeAPI()
        let health = FakeHealth()
        let today = LocalDay.today
        health.dailyToReturn = days(70, until: today)
        let (coach, _) = await setUp(api, health: health)
        await coach.agree()
        XCTAssertEqual(api.consents, ["grant:health_sync:\(CoachTerms.version)"])
        XCTAssertTrue(coach.isSharing)
        XCTAssertEqual(api.uploads.count, 1)
        XCTAssertEqual(api.uploads[0].count, 60, "first upload is capped at 60 days")
        await coach.refresh(today: today)
        XCTAssertEqual(api.uploads.count, 1, "already uploaded today")
    }

    func testConsentLostOnServerStopsSharing() async {
        let api = FakeAPI()
        let health = FakeHealth()
        health.dailyToReturn = days(3, until: .today)
        let (coach, _) = await setUp(api, health: health)
        api.uploadFailure = .server(status: 403, code: "consent_required", message: "x")
        await coach.agree()
        XCTAssertFalse(coach.isSharing)
    }

    func testStopSharingRevokes() async {
        let api = FakeAPI()
        let (coach, _) = await setUp(api)
        await coach.agree()
        await coach.stopSharing()
        XCTAssertFalse(coach.isSharing)
        XCTAssertEqual(api.consents.last, "revoke:health_sync")
    }

    func testAcceptWaitsForTheJobThenReloads() async {
        let api = FakeAPI()
        let s = Suggestion(ruleId: "S1", group: .safety, scope: .today, title: "Swap today's run for an easy spin",
                           reason: "HRV is 24% below your normal.")
        api.pendingSuggestions = [s]
        let (coach, _) = await setUp(api)
        await coach.refresh()
        XCTAssertEqual(coach.pending.map(\.id), [s.id])
        await coach.accept(s, pollEvery: .milliseconds(1))
        XCTAssertTrue(api.calls.contains("acceptSuggestion"))
        XCTAssertTrue(coach.pending.isEmpty)
        XCTAssertNil(coach.errorMessage)
    }

    func testDeclineRemovesIt() async {
        let api = FakeAPI()
        let s = Suggestion(ruleId: "W1", group: .adherence, scope: .week, title: "Lighter week", reason: "Two sessions missed.")
        api.pendingSuggestions = [s]
        let (coach, _) = await setUp(api)
        await coach.refresh()
        await coach.decline(s)
        XCTAssertTrue(coach.pending.isEmpty)
    }

    func testAcceptingADecidedSuggestionExplains() async {
        let api = FakeAPI()
        let s = Suggestion(ruleId: "P1", group: .progress, scope: .program, title: "Build faster", reason: "Endurance is building.")
        let (coach, _) = await setUp(api)
        await coach.accept(s, pollEvery: .milliseconds(1))
        XCTAssertNotNil(coach.errorMessage)
    }

    func testLocalReadinessWhenTheServerHasNone() async {
        let api = FakeAPI()
        let health = FakeHealth()
        let today = LocalDay.today
        var metrics = days(20, until: today.adding(days: -2))
        metrics.append(DailyMetrics(date: today.adding(days: -1), restingHr: 58, hrvMs: 40))
        metrics.append(DailyMetrics(date: today, restingHr: 58, hrvMs: 40))
        health.dailyToReturn = metrics
        let (coach, _) = await setUp(api, health: health)
        await coach.refresh(today: today)
        XCTAssertEqual(coach.readiness?.status, .red)
    }
}
