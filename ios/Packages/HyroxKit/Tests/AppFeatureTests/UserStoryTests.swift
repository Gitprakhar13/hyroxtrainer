import AuthKit
import XCTest
@testable import AppFeature
@testable import HyroxCore

/// User stories at the model level, with fakes for the server. When testing
/// finds a bug, pin it here with XCTExpectFailure so the suite stays green;
/// the test turns red (unexpected pass) once the bug is fixed, and then the
/// XCTExpectFailure comes out.
@MainActor
final class UserStoryTests: XCTestCase {

    // MARK: Sign up, then questions, then a plan

    func testSignUpThenQuestionsThenPlanBelongsToTheAccount() async {
        let api = FakeAPI()
        let app = AppModel(config: nil, configProblem: nil, store: LocalStore(inMemory: true),
                           backend: PreviewBackend(user: nil), api: api, planCache: .none)
        await app.start()
        guard case .guest = app.auth.state else { return XCTFail("first launch is a silent guest") }

        app.startOwnPlan()
        XCTAssertEqual(app.accountSheet, .signUp, "Make It Mine asks for an account first")
        await app.auth.complete(with: IDTokenCredential(provider: .apple, idToken: "t", rawNonce: "n", fullName: "Sam Park"))
        app.accountSheet = nil
        app.accountSheetClosed()
        XCTAssertTrue(app.showIntake, "the questions open once signed in")

        await app.plans.build(IntakeAnswers(), pollEvery: .milliseconds(1))
        let accepted = await app.plans.acceptDraft()
        XCTAssertTrue(accepted)
        XCTAssertEqual(app.plans.activePlan?.status, .active)
    }

    // MARK: Questions: everything asked is used

    func testAboutYouAnswersAreSentWithThePlanRequest() throws {
        var answers = IntakeAnswers()
        answers.experience = .manyRaces
        answers.age = 41
        answers.heightCm = 180
        answers.weightKg = 82
        let json = try XCTUnwrap(String(data: CoreAPIClient.encoder.encode(answers.request()), encoding: .utf8))
        XCTAssertTrue(json.contains("experience"), "experience")
        XCTAssertTrue(json.contains("41"), "age")
        XCTAssertTrue(json.contains("180"), "height")
        XCTAssertTrue(json.contains("82"), "weight")
    }

    func testRaceDateRules() {
        var answers = IntakeAnswers()
        let today = LocalDay(iso: "2026-11-27")!
        answers.raceDate = today.adding(days: 10).date()
        XCTAssertNotNil(answers.raceDateProblem(today: today), "under two weeks is refused")
        answers.raceDate = today.adding(days: 14 * 7).date()
        XCTAssertNil(answers.raceDateProblem(today: today), "the default, 14 weeks out, is fine")
        answers.raceDate = nil
        XCTAssertNil(answers.raceDateProblem(today: today), "no race booked is fine")
    }

    // MARK: Plan generation: closing the questions while it builds

    func testClosingWhileBuildingDoesNotLeaveAStaleDraft() async {
        let api = FakeAPI()
        api.jobsUntilDone = 4
        let store = PlanStore(api: api, cache: .none)
        store.abandonedPollEvery = .milliseconds(1)
        let build = Task { await store.build(IntakeAnswers(), pollEvery: .milliseconds(30)) }
        try? await Task.sleep(for: .milliseconds(40))
        store.discardDraft() // the person taps Close on "Building your plan"
        await build.value
        XCTAssertEqual(store.generation, .idle)
    }

    // MARK: Moving a session: only days the server accepts

    func testMoveOptionsStayInsideTheSessionsWeek() {
        // Two weeks; the session is on Saturday of week 1.
        var plan = FakeAPI().draft
        let week1 = plan.phases[0].weeks[0]
        plan.phases[0].weeks[0].sessions[0].scheduledOn = week1.startDate.adding(days: 5)
        var week2 = week1
        week2.id = UUID(); week2.number = 2; week2.startDate = week1.startDate.adding(days: 7)
        week2.sessions = week1.sessions.map { var s = $0; s.id = UUID(); s.scheduledOn = week2.startDate; return s }
        plan.phases[0].weeks.append(week2)
        plan.phases[0].lastWeek = 2
        plan.endDate = week2.startDate.adding(days: 6)
        let session = plan.weeks[0].sessions[0]
        let week = plan.weeks[0]
        let options = SessionSheetModel.moveOptions(for: session, plan: plan, today: week.startDate)
        XCTAssertFalse(options.isEmpty)
        let weekEnd = week.startDate.adding(days: 6)
        XCTAssertTrue(options.allSatisfy { $0.day <= weekEnd }, "offered: \(options.map(\.day.iso))")
    }

    // MARK: Sign out forgets everything on this phone

    func testSignOutForgetsSkipReasons() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: PlanCache(directory: dir))
        await store.build(IntakeAnswers(), pollEvery: .milliseconds(1))
        _ = await store.acceptDraft()
        store.reset()
        XCTAssertNil(store.activePlan)
        XCTAssertTrue(store.history.isEmpty)
        XCTAssertTrue(store.skipReasons.isEmpty)
        XCTAssertTrue(PlanStore(api: api, cache: PlanCache(directory: dir)).skipReasons.isEmpty, "cache is cleared")
    }

    func testSigningOutSendsWaitingWorkoutsAndNeverDropsThemSilently() async {
        let api = FakeAPI()
        let app = AppModel.preview(user: AuthUser(id: UUID(), isGuest: false, providers: [.apple]), api: api)
        await app.start()
        api.offline = true
        _ = await app.plans.log(CreateLogRequest(sessionId: nil, kind: "run", status: .completed, durationMinutes: 30, rpe: 4))
        let offline = await app.signOut()
        XCTAssertFalse(offline, "asks first")
        XCTAssertEqual(app.plans.pendingLogs.count, 1)
        XCTAssertNotNil(app.auth.state.user)

        api.offline = false
        let online = await app.signOut()
        XCTAssertTrue(online)
        XCTAssertEqual(api.loggedRequests.count, 1, "sent before the phone was cleared")
        XCTAssertNil(app.auth.state.user)
    }

    // MARK: Plan switching

    func testSwitchingPlansMakesTheOtherOneActive() async {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        let other = PlanSummary(id: api.draft.id, name: "Training block", tier: "finisher", status: .paused,
                                startDate: api.draft.startDate, endDate: api.draft.endDate, raceDate: nil, goalType: "finish",
                                targetSeconds: nil)
        await store.switchTo(other)
        XCTAssertEqual(store.activePlan?.id, api.draft.id)
        XCTAssertNil(store.errorMessage)
    }
}
