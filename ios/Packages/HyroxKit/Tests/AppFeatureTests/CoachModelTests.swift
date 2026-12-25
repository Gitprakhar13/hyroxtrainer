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
        let coach = CoachModel(api: api, health: healthModel, plans: plans, notifications: notifications, defaults: defaults)
        coach.uploadPoll = .milliseconds(1)
        return (coach, plans)
    }

    private var notifications: NotificationModel?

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

    func testStoppingOfflineIsRetriedUntilTheServerConfirms() async {
        let api = FakeAPI()
        let health = FakeHealth()
        health.dailyToReturn = days(3, until: .today)
        let (coach, _) = await setUp(api, health: health)
        await coach.agree()
        let uploads = api.uploads.count
        api.offline = true
        await coach.stopSharing()
        XCTAssertFalse(coach.isSharing)
        XCTAssertTrue(coach.isStopping, "the server still has the uploads")
        XCTAssertFalse(coach.canOffer)

        api.offline = false
        await coach.refresh()
        XCTAssertFalse(coach.isStopping)
        XCTAssertFalse(coach.isSharing)
        XCTAssertEqual(api.consents.last, "revoke:health_sync")
        XCTAssertEqual(api.uploads.count, uploads, "nothing is sent after stopping")
    }

    func testSharingFollowsTheAccountOnTheServer() async {
        let api = FakeAPI()
        let (coach, _) = await setUp(api)
        let me = UUID()
        coach.accountChanged(to: me)
        api.serverConsents = [Consent(scope: CoachTerms.scope, policyVersion: CoachTerms.version)]
        await coach.refresh()
        XCTAssertTrue(coach.isSharing, "agreed on another phone")

        coach.accountChanged(to: nil)
        XCTAssertFalse(coach.isSharing, "signed out")
        api.serverConsents = []
        coach.accountChanged(to: UUID())
        await coach.refresh()
        XCTAssertFalse(coach.isSharing, "the next account hasn't agreed")
    }

    func testNewTermsPauseSharingUntilAnswered() async {
        let api = FakeAPI()
        let health = FakeHealth()
        health.dailyToReturn = days(3, until: .today)
        let (coach, _) = await setUp(api, health: health)
        api.serverConsents = [Consent(scope: CoachTerms.scope, policyVersion: "hs-old")]
        await coach.refresh()
        XCTAssertTrue(coach.termsChanged)
        XCTAssertFalse(coach.isSharing)
        XCTAssertTrue(api.uploads.isEmpty, "nothing is sent under the old terms")
        await coach.stopSharing()
        XCTAssertFalse(coach.termsChanged)
        XCTAssertEqual(api.consents.last, "revoke:health_sync", "stopping deletes what was sent before")
    }

    func testAStopWaitsForItsOwnAccount() async {
        let api = FakeAPI()
        let (coach, _) = await setUp(api)
        let me = UUID()
        coach.accountChanged(to: me)
        await coach.agree()
        api.offline = true
        await coach.stopSharing()
        coach.accountChanged(to: nil)
        api.offline = false
        coach.accountChanged(to: UUID())
        await coach.refresh()
        XCTAssertFalse(coach.isStopping)
        XCTAssertFalse(api.consents.contains("revoke:health_sync"), "someone else's sharing is not touched")

        coach.accountChanged(to: me)
        XCTAssertTrue(coach.isStopping)
        await coach.refresh()
        XCTAssertFalse(coach.isStopping)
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

    func testAcceptingADecidedSuggestionQuietlyRemovesIt() async {
        let api = FakeAPI()
        let s = Suggestion(ruleId: "P1", group: .progress, scope: .program, title: "Build faster", reason: "Endurance is building.")
        api.todaySuggestion = s
        let (coach, _) = await setUp(api)
        XCTAssertEqual(coach.pending.map(\.id), [s.id], "Today's saved copy shows it")
        // Decided on another phone: the server no longer has it pending.
        await coach.accept(s, pollEvery: .milliseconds(1))
        XCTAssertNil(coach.errorMessage)
        XCTAssertTrue(coach.pending.isEmpty, "the stale card goes, even before Today reloads")
    }

    func testDismissHidesTheCardAtOnceAndBringsItBackWhenOffline() async {
        let api = FakeAPI()
        let s = Suggestion(ruleId: "W1", group: .adherence, scope: .week, title: "Lighter week", reason: "Two sessions missed.")
        api.pendingSuggestions = [s]
        let (coach, _) = await setUp(api)
        await coach.refresh()
        api.offline = true
        await coach.decline(s)
        XCTAssertEqual(coach.pending.map(\.id), [s.id], "not dismissed on the server, so it stays")
        XCTAssertNotNil(coach.errorMessage)
        api.offline = false
        await coach.decline(s)
        XCTAssertTrue(coach.pending.isEmpty)
        XCTAssertTrue(api.calls.contains("declineSuggestion"))
    }

    func testExpiredSuggestionsAreNotShown() async {
        let api = FakeAPI()
        let old = Suggestion(ruleId: "W1", group: .adherence, scope: .week, title: "Lighter week", reason: "Missed.",
                             expiresAt: .now.addingTimeInterval(-60))
        api.todaySuggestion = old
        let (coach, _) = await setUp(api)
        XCTAssertTrue(coach.pending.isEmpty)
    }

    /// Today's planned run at effort 8, and two signs off this morning.
    private func badMorning(_ api: FakeAPI, today: LocalDay = .today) -> FakeHealth {
        api.draft.phases[0].weeks[0].startDate = today
        api.draft.phases[0].weeks[0].sessions[0].scheduledOn = today
        api.draft.phases[0].weeks[0].sessions[0].targetRpe = 8
        api.draft.phases[0].weeks[0].sessions[0].targetMinutes = 50
        let health = FakeHealth()
        health.dailyToReturn = days(30, until: today.adding(days: -1)) + [DailyMetrics(date: today, restingHr: 60, hrvMs: 40, sleepMinutes: 420)]
        return health
    }

    func testABadMorningOffersAnEasierWorkoutOnce() async throws {
        let api = FakeAPI()
        let (coach, plans) = await setUp(api, health: badMorning(api))
        XCTAssertNil(coach.easierToday, "nothing before Health is read")
        await coach.refresh()
        XCTAssertEqual(coach.recovery?.isLow, true)
        let offer = try XCTUnwrap(coach.easierToday)
        XCTAssertEqual(offer.minutes, 40)
        await coach.makeEasier(offer, pollEvery: .milliseconds(1))
        XCTAssertTrue(api.calls.contains("ease"))
        XCTAssertNil(coach.errorMessage)
        XCTAssertNil(coach.easierToday, "decided for today")
        XCTAssertEqual(plans.activePlan?.weeks[0].sessions[0].targetMinutes, 40, "Today shows the change at once")
    }

    func testKeepingThePlanAsksTheServerForNothing() async throws {
        let api = FakeAPI()
        let (coach, _) = await setUp(api, health: badMorning(api))
        await coach.refresh()
        await coach.keepPlan(try XCTUnwrap(coach.easierToday))
        XCTAssertNil(coach.easierToday)
        XCTAssertFalse(api.calls.contains("ease"))
    }

    func testTheCoachsOwnSuggestionIsUsedWhenThereIsOne() async throws {
        let api = FakeAPI()
        api.pendingSuggestions = [Suggestion(ruleId: "W3", group: .safety, scope: .today, title: "Ease today's session", reason: "")]
        let (coach, plans) = await setUp(api, health: badMorning(api))
        await coach.refresh()
        await coach.makeEasier(try XCTUnwrap(coach.easierToday), pollEvery: .milliseconds(1))
        XCTAssertTrue(api.calls.contains("acceptSuggestion"))
        XCTAssertEqual(plans.activePlan?.weeks[0].sessions[0].targetMinutes, 40, "Today shows the change at once")
        XCTAssertFalse(api.calls.contains("ease"), "not made easier twice")
    }

    func testAnOlderServerKeepsTheOfferAndSaysSo() async throws {
        let api = FakeAPI()
        api.canEase = false
        let (coach, _) = await setUp(api, health: badMorning(api))
        await coach.refresh()
        await coach.makeEasier(try XCTUnwrap(coach.easierToday), pollEvery: .milliseconds(1))
        XCTAssertNotNil(coach.errorMessage)
        XCTAssertNotNil(coach.easierToday)
    }

    func testAnEasyDayIsNotMadeEasier() async {
        let api = FakeAPI()
        let health = badMorning(api)
        api.draft.phases[0].weeks[0].sessions[0].targetRpe = 4
        let (coach, _) = await setUp(api, health: health)
        await coach.refresh()
        XCTAssertEqual(coach.recovery?.isLow, true)
        XCTAssertNil(coach.easierToday)
    }

    func testHowYouFeelCountsTodayAndIsNeverSent() async {
        let api = FakeAPI()
        let health = FakeHealth()
        health.dailyToReturn = days(30, until: .today)
        let (coach, _) = await setUp(api, health: health)
        await coach.agree()
        await coach.refresh()
        XCTAssertEqual(coach.recovery?.judged.count, 3)
        coach.setFeel(.wornOut)
        XCTAssertEqual(coach.recovery?.off.map(\.kind), [.feel])
        await coach.refresh()
        XCTAssertEqual(coach.feel, .wornOut, "kept for the day")
        XCTAssertEqual(api.uploads.count, 1)
        coach.setFeel(.wornOut)
        XCTAssertNil(coach.feel, "a second tap takes it back")
    }

    func testUploadWaitsForTheCoachThenRefreshesToday() async {
        let api = FakeAPI()
        let health = FakeHealth()
        health.dailyToReturn = days(10, until: .today)
        let (coach, _) = await setUp(api, health: health)
        api.jobsUntilDone = 2
        await coach.agree()
        XCTAssertEqual(api.uploads.count, 1)
        XCTAssertEqual(api.calls.filter { $0 == "job" }.count, 2, "polled until the coach run finished")
    }

    func testAgreeingAsksForNotificationsAndRegistersThePhone() async {
        let api = FakeAPI()
        let permission = FakePushPermission(answer: true)
        let defaults = UserDefaults(suiteName: "push-test-\(UUID())")!
        let model = NotificationModel(api: api, permission: permission, defaults: defaults, environment: "sandbox")
        notifications = model
        let (coach, _) = await setUp(api)
        await coach.agree()
        XCTAssertEqual(permission.requests, 1)
        XCTAssertEqual(permission.registers, 1)
        await model.register("ab12", timeZone: TimeZone(identifier: "America/Chicago")!)
        XCTAssertEqual(api.pushTokens, ["put:ab12:sandbox:America/Chicago"])
        XCTAssertEqual(model.token, "ab12")
        await model.signOut()
        XCTAssertEqual(api.pushTokens.last, "delete:ab12")
        XCTAssertNil(model.token)
        // Next launch: allowed already, so it registers again without asking.
        await model.refresh()
        XCTAssertEqual(permission.requests, 1)
        XCTAssertEqual(permission.registers, 2)
    }

    func testAlreadySharingIsOfferedNotificationsOnce() async {
        let api = FakeAPI()
        let permission = FakePushPermission(answer: false)
        notifications = NotificationModel(api: api, permission: permission,
                                          defaults: UserDefaults(suiteName: "push-test-\(UUID())")!)
        let (coach, _) = await setUp(api)
        await coach.agree()
        await coach.refresh()
        await coach.refresh()
        XCTAssertEqual(permission.requests, 1)
        XCTAssertEqual(permission.registers, 0, "declined: no token")
    }
}

final class FakePushPermission: PushPermission, @unchecked Sendable {
    var answer: Bool
    private var decided: Bool?
    private(set) var requests = 0
    @MainActor private(set) var registers = 0
    init(answer: Bool) { self.answer = answer }
    func isAllowed() async -> Bool? { decided }
    func request() async -> Bool { requests += 1; decided = answer; return answer }
    @MainActor func register() { registers += 1 }
}
