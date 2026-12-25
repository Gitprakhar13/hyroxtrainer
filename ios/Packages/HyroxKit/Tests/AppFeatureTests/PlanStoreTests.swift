import XCTest
@testable import AppFeature
@testable import HyroxCore

/// Scripted Core API: answers from small hand-built values.
final class FakeAPI: CoreAPI, @unchecked Sendable {
    var jobsUntilDone = 2
    var jobFails = false
    var offline = false
    var activePlanId: UUID?
    /// The suggestion GET /today carries (it can go stale on the phone).
    var todaySuggestion: Suggestion?
    var draft: PlanTree
    private(set) var logKeys: [String] = []
    private(set) var loggedRequests: [CreateLogRequest] = []
    private(set) var calls: [String] = []
    var failNextLog = false
    /// Sessions a rebuilt plan no longer has.
    var goneSessions: Set<UUID> = []
    private(set) var patches: [SessionPatch] = []
    /// Error thrown by the next log call when `failNextLog` is set.
    var logFailure: CoreAPIError = .server(status: 503, code: "unavailable", message: "Try again")

    init() {
        let day = LocalDay(iso: "2026-11-30")!
        let session = PlannedSession(id: UUID(), scheduledOn: day, type: "easy_run", kind: .run, title: "Easy run",
                                     targetMinutes: 45, targetRpe: 4, isKey: false, source: "generated", status: .planned,
                                     rationale: nil, blocks: [])
        let week = PlanWeek(id: UUID(), number: 1, startDate: day, plannedLoad: 180, isDeload: false, sessions: [session])
        draft = PlanTree(id: UUID(), name: "Race plan", tier: "racer", status: .draft, startDate: day, endDate: day.adding(days: 6),
                         currentVersion: 1, generator: "template", goal: nil, targets: nil, prediction: nil,
                         phases: [PlanPhase(id: UUID(), position: 1, type: "base", firstWeek: 1, lastWeek: 1, focus: nil, weeks: [week])])
    }

    private func check() throws { if offline { throw CoreAPIError.offline } }

    // Coach
    private(set) var consents: [String] = []
    private(set) var uploads: [[DailyMetrics]] = []
    var pendingSuggestions: [Suggestion] = []
    var uploadFailure: CoreAPIError?

    func grantConsent(_ scope: String, policyVersion: String) async throws {
        try check(); consents.append("grant:\(scope):\(policyVersion)")
        serverConsents.removeAll { $0.scope == scope }
        serverConsents.append(Consent(scope: scope, policyVersion: policyVersion))
    }

    func revokeConsent(_ scope: String) async throws {
        try check(); consents.append("revoke:\(scope)")
        serverConsents.removeAll { $0.scope == scope }
    }

    /// What the server has on record; set it to act as another phone.
    var serverConsents: [Consent] = []
    func activeConsents() async throws -> [Consent] { try check(); return serverConsents }
    func leaveGuest() async throws { try check(); calls.append("leaveGuest") }
    var appleFails = false
    func revokeApple(authorizationCode: String) async throws {
        try check(); calls.append("revokeApple:\(authorizationCode)")
        if appleFails { throw CoreAPIError.server(status: 500, code: "internal", message: "x") }
    }

    private(set) var pushTokens: [String] = []
    func registerPushToken(_ token: String, environment: String, timeZone: String) async throws {
        try check(); pushTokens.append("put:\(token):\(environment):\(timeZone)")
    }
    func unregisterPushToken(_ token: String) async throws { try check(); pushTokens.append("delete:\(token)") }

    func uploadDailyMetrics(_ days: [DailyMetrics]) async throws -> DailyMetricsStored {
        try check()
        if let uploadFailure { throw uploadFailure }
        uploads.append(days)
        return DailyMetricsStored(stored: days.count, jobId: UUID())
    }

    func suggestions() async throws -> [Suggestion] { try check(); return pendingSuggestions.filter { $0.status == .pending } }

    func accept(suggestion id: UUID, idempotencyKey: String) async throws -> SuggestionAccepted {
        try check(); calls.append("acceptSuggestion")
        guard let i = pendingSuggestions.firstIndex(where: { $0.id == id && $0.status == .pending }) else {
            throw CoreAPIError.server(status: 409, code: "not_pending", message: "Already decided")
        }
        pendingSuggestions[i].status = .applying
        jobsUntilDone = 1
        draft.phases[0].weeks[0].sessions[0].targetMinutes = 40
        return SuggestionAccepted(jobId: UUID(), suggestion: pendingSuggestions[i])
    }

    /// An older server doesn't have this route.
    var canEase = true
    func ease(session id: UUID) async throws -> SuggestionAccepted {
        try check(); calls.append("ease")
        guard canEase else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Not found") }
        jobsUntilDone = 1
        draft.phases[0].weeks[0].sessions[0].targetMinutes = 40
        return SuggestionAccepted(jobId: UUID(), suggestion: Suggestion(ruleId: "ME-ease", group: .safety, scope: .today,
                                                                       title: "Make today easier", reason: "", status: .applying))
    }

    func decline(suggestion id: UUID, reason: String?) async throws -> Suggestion {
        try check(); calls.append("declineSuggestion")
        guard let i = pendingSuggestions.firstIndex(where: { $0.id == id }) else { throw CoreAPIError.offline }
        pendingSuggestions[i].status = .declined
        return pendingSuggestions[i]
    }

    // Account
    var profile = Me(id: UUID(), isGuest: false, email: "a@example.com")
    var storedPhoto: Data?
    var deleted = false
    var takenUsernames: Set<String> = ["taken"]

    func me() async throws -> Me {
        try check()
        if deleted { throw CoreAPIError.server(status: 401, code: "unauthorized", message: "Sign in again") }
        return profile
    }

    func updateProfile(_ patch: ProfilePatch) async throws -> Me {
        try check(); calls.append("updateProfile")
        if let tag = patch.username, takenUsernames.contains(tag.lowercased()) {
            throw CoreAPIError.server(status: 409, code: "username_taken", message: "That username is taken")
        }
        if patch.clearUsername { profile.username = nil } else if let tag = patch.username { profile.username = tag }
        if let name = patch.displayName { profile.displayName = name }
        if let source = patch.nameSource { profile.nameSource = source }
        if let seed = patch.avatarSeed { profile.avatarSeed = seed }
        return profile
    }

    func photo() async throws -> Data? { try check(); return storedPhoto }
    func uploadPhoto(_ jpeg: Data) async throws {
        try check(); storedPhoto = jpeg; profile.photoUpdatedAt = Date()
    }
    func deletePhoto() async throws { try check(); storedPhoto = nil; profile.photoUpdatedAt = nil }
    func deleteAccount() async throws { try check(); calls.append("deleteAccount"); deleted = true }

    func createPlan(_ request: CreatePlanRequest, idempotencyKey: String) async throws -> CreatePlanResponse {
        try check(); calls.append("create")
        return CreatePlanResponse(jobId: UUID(), goalId: UUID())
    }

    func job(_ id: UUID) async throws -> JobStatus {
        try check(); calls.append("job")
        jobsUntilDone -= 1
        if jobsUntilDone > 0 { return JobStatus(id: id, kind: "plan.generate", status: "running", result: nil, error: nil) }
        if jobFails { return JobStatus(id: id, kind: "plan.generate", status: "dead", result: nil, error: "x") }
        return JobStatus(id: id, kind: "plan.generate", status: "succeeded", result: .init(planId: draft.id, generator: "template"), error: nil)
    }

    var summaries: [PlanSummary] = []
    var deleteFailure: CoreAPIError?
    private(set) var deletedPlans: [UUID] = []
    func plans() async throws -> [PlanSummary] { try check(); return summaries }
    func delete(plan id: UUID) async throws {
        try check()
        if let deleteFailure { throw deleteFailure }
        deletedPlans.append(id)
        summaries.removeAll { $0.id == id }
    }

    func plan(_ id: UUID) async throws -> PlanTree {
        try check()
        var p = draft
        if id == activePlanId { p.status = .active }
        if let fiveK { p.benchmarks = PlanBenchmarks(fiveKmS: fiveK) }
        return p
    }

    private(set) var fiveK: Int?
    func setFiveK(plan id: UUID, seconds: Int) async throws -> JobQueued {
        try check(); calls.append("setFiveK")
        fiveK = seconds
        jobsUntilDone = 2
        return JobQueued(jobId: UUID())
    }

    func accept(plan id: UUID) async throws -> PlanTree {
        try check(); calls.append("accept")
        activePlanId = id
        var p = draft
        p.status = .active
        return p
    }

    func activate(plan id: UUID) async throws -> PlanTree { try await accept(plan: id) }
    private(set) var archived: [UUID] = []
    func archive(plan id: UUID) async throws -> PlanTree {
        try check(); archived.append(id)
        var p = draft
        p.status = .archived
        return p
    }
    /// Same rule as the server: a move stays inside the session's week.
    func update(session id: UUID, _ patch: SessionPatch) async throws -> PlannedSession {
        try check(); calls.append("update"); patches.append(patch)
        let week = draft.weeks[0]
        guard var session = week.sessions.first(where: { $0.id == id }) else { throw CoreAPIError.offline }
        if let day = patch.scheduledOn {
            guard day >= week.startDate, day <= week.startDate.adding(days: 6) else {
                throw CoreAPIError.server(status: 422, code: "outside_week", message: "Sessions can only move within their week")
            }
            session.scheduledOn = day
        }
        if let status = patch.status { session.status = status }
        return session
    }

    func today(_ day: LocalDay) async throws -> Today {
        try check()
        let plan = activePlanId.map { TodayPlan(id: $0, name: "Race plan", raceDate: nil, targetSeconds: nil, daysToRace: nil) }
        return Today(date: day, plan: plan, week: nil, sessions: plan == nil ? [] : draft.weeks[0].sessions, nextSession: nil, logs: [],
                     suggestion: todaySuggestion)
    }

    func log(_ request: CreateLogRequest, idempotencyKey: String) async throws -> WorkoutLog {
        try check()
        if let id = request.sessionId, goneSessions.contains(id) {
            throw CoreAPIError.server(status: 404, code: "not_found", message: "Session not found")
        }
        logKeys.append(idempotencyKey)
        loggedRequests.append(request)
        if failNextLog { failNextLog = false; throw logFailure }
        return WorkoutLog(id: UUID(), planId: activePlanId, sessionId: request.sessionId, completedAt: request.completedAt,
                          status: request.status, kind: "run", durationMinutes: request.durationMinutes, rpe: request.rpe,
                          painFlag: request.painFlag, notes: request.notes, load: 0)
    }

    /// The server's workouts, newest first.
    var serverLogs: [WorkoutLog] = []
    var logPageSize = 2
    func logs(from: LocalDay, to: LocalDay) async throws -> [WorkoutLog] {
        try check()
        return serverLogs.filter { from <= LocalDay($0.completedAt) && LocalDay($0.completedAt) <= to }
    }
    func deleteLog(_ id: UUID) async throws {
        try check(); calls.append("deleteLog")
        guard serverLogs.contains(where: { $0.id == id }) else {
            throw CoreAPIError.server(status: 404, code: "not_found", message: "Log not found")
        }
        serverLogs.removeAll { $0.id == id }
    }
    func exportData() async throws -> Data { try check(); return Data("{}".utf8) }
    func shareLog(_ id: UUID, on: Bool) async throws -> WorkoutLog {
        try check()
        let i = serverLogs.firstIndex { $0.id == id }!
        serverLogs[i].followersSee = on
        return serverLogs[i]
    }
    func logs(after cursor: UUID) async throws -> LogPage {
        try check()
        let rest = Array(serverLogs.drop { $0.id != cursor }.dropFirst())
        let page = Array(rest.prefix(logPageSize))
        return LogPage(logs: page, nextCursor: page.count == logPageSize ? page.last?.id : nil)
    }
}

@MainActor
final class PlanStoreTests: XCTestCase {
    func testBuildPollsUntilTheDraftIsReadyThenAccepts() async {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        await store.build(IntakeAnswers(), pollEvery: .milliseconds(1))
        XCTAssertEqual(store.generation, .ready(api.draft))
        XCTAssertEqual(api.calls, ["create", "job", "job"])
        XCTAssertNil(store.activePlan)

        let accepted = await store.acceptDraft()
        XCTAssertTrue(accepted)
        XCTAssertEqual(store.generation, .idle)
        XCTAssertEqual(store.activePlan?.id, api.draft.id)
        XCTAssertEqual(store.today?.sessions.count, 1)
    }

    func testClosingTheQuestionsWhileBuildingLeavesNoDraftBehind() async throws {
        let api = FakeAPI()
        api.jobsUntilDone = 3
        let store = PlanStore(api: api, cache: .none)
        store.abandonedPollEvery = .milliseconds(1)
        let building = Task { await store.build(IntakeAnswers(), pollEvery: .milliseconds(50)) }
        for _ in 0..<500 where !api.calls.contains("job") { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(store.generation, .building)

        store.discardDraft() // the person taps Close
        await building.value
        XCTAssertEqual(store.generation, .idle, "the old draft never shows up when the questions open again")
        XCTAssertEqual(api.archived, [api.draft.id], "the draft that still landed is archived on the server")
        XCTAssertNil(store.activePlan)
    }

    func testADroppedConnectionDoesNotEndABuild() async throws {
        let api = FakeAPI()
        api.jobsUntilDone = 3
        let store = PlanStore(api: api, cache: .none)
        let building = Task { await store.build(IntakeAnswers(), pollEvery: .milliseconds(10)) }
        for _ in 0..<500 where !api.calls.contains("job") { try await Task.sleep(for: .milliseconds(1)) }
        api.offline = true // iOS cuts the connection when the app goes to the background
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(store.generation, .building)
        XCTAssertEqual(store.buildStage, .writing)
        api.offline = false
        await building.value
        XCTAssertEqual(store.generation, .ready(api.draft))
    }

    func testABuildThatStaysOfflineFailsAndTryAgainKeepsTheJob() async throws {
        let api = FakeAPI()
        api.jobsUntilDone = 1_000
        let store = PlanStore(api: api, cache: .none)
        let building = Task { await store.build(IntakeAnswers(), pollEvery: .milliseconds(1)) }
        for _ in 0..<500 where !api.calls.contains("job") { try await Task.sleep(for: .milliseconds(1)) }
        api.offline = true
        await building.value
        XCTAssertEqual(store.generation, .failed(CoreAPIError.offline.message))
        XCTAssertTrue(store.isBuildUnderWay, "the bar still offers Try Again")
        api.offline = false
        api.jobsUntilDone = 1
        await store.retryBuild(pollEvery: .milliseconds(1))
        XCTAssertEqual(store.generation, .ready(api.draft))
        XCTAssertEqual(api.calls.filter { $0 == "create" }.count, 1)
    }

    func testABuildIsPickedUpAgainAfterTheAppWasClosed() async throws {
        let api = FakeAPI()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        await PlanStore(api: api, cache: PlanCache(directory: dir)).build(IntakeAnswers(), pollEvery: .milliseconds(1))

        let reopened = PlanStore(api: api, cache: PlanCache(directory: dir))
        XCTAssertEqual(reopened.generation, .idle)
        await reopened.resumeBuild(pollEvery: .milliseconds(1))?.value
        XCTAssertEqual(reopened.generation, .ready(api.draft))
        XCTAssertEqual(api.calls.filter { $0 == "create" }.count, 1)
        let accepted = await reopened.acceptDraft()
        XCTAssertTrue(accepted)
        XCTAssertNil(PlanStore(api: api, cache: PlanCache(directory: dir)).resumeBuild(), "a started plan is not offered again")
    }

    func testABuildStartedElsewhereIsNotOfferedAgain() async throws {
        let api = FakeAPI()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        await PlanStore(api: api, cache: PlanCache(directory: dir)).build(IntakeAnswers(), pollEvery: .milliseconds(1))
        api.activePlanId = api.draft.id
        let reopened = PlanStore(api: api, cache: PlanCache(directory: dir))
        await reopened.resumeBuild(pollEvery: .milliseconds(1))?.value
        XCTAssertEqual(reopened.generation, .idle)
    }

    func testGoingBackFromThePreviewArchivesTheDraft() async throws {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        await store.build(IntakeAnswers(), pollEvery: .milliseconds(1))
        XCTAssertEqual(store.generation, .ready(api.draft))
        store.discardDraft()
        XCTAssertEqual(store.generation, .idle)
        for _ in 0..<500 where api.archived.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(api.archived, [api.draft.id])
    }

    func testAnswersAreKeptUntilThePlanStarts() async throws {
        let api = FakeAPI()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PlanStore(api: api, cache: PlanCache(directory: dir))
        XCTAssertNil(store.intakeDraft)
        var draft = IntakeDraft(units: .us)
        draft.step = 2
        draft.answers.daysPerWeek = 5
        store.keepIntake(draft)
        store.discardDraft() // the person taps Close

        let reopened = PlanStore(api: api, cache: PlanCache(directory: dir))
        XCTAssertEqual(reopened.intakeDraft?.step, 2)
        XCTAssertEqual(reopened.intakeDraft?.answers.daysPerWeek, 5)
        await reopened.build(draft.toSend, pollEvery: .milliseconds(1))
        let accepted = await reopened.acceptDraft()
        XCTAssertTrue(accepted)
        XCTAssertNil(reopened.intakeDraft)
        XCTAssertNil(PlanStore(api: api, cache: PlanCache(directory: dir)).intakeDraft)
    }

    func testFiveKTimeWaitsForTheJobThenReloadsThePlan() async {
        let api = FakeAPI()
        api.activePlanId = api.draft.id
        let store = PlanStore(api: api, cache: .none)
        await store.refresh(day: LocalDay(iso: "2026-11-30")!)
        XCTAssertNil(store.activePlan?.benchmarks)
        let saved = await store.setFiveK(seconds: 1680, pollEvery: .milliseconds(1))
        XCTAssertTrue(saved)
        XCTAssertEqual(api.calls.filter { $0 == "setFiveK" || $0 == "job" }, ["setFiveK", "job", "job"])
        XCTAssertEqual(store.activePlan?.benchmarks?.fiveKmS, 1680)
        XCTAssertEqual(store.activePlan?.status, .active)
    }

    func testFiveKTimeOfflineSaysSo() async {
        let api = FakeAPI()
        api.activePlanId = api.draft.id
        let store = PlanStore(api: api, cache: .none)
        await store.refresh(day: LocalDay(iso: "2026-11-30")!)
        api.offline = true
        let saved = await store.setFiveK(seconds: 1680, pollEvery: .milliseconds(1))
        XCTAssertFalse(saved)
        XCTAssertEqual(store.errorMessage, CoreAPIError.offline.message)
    }

    func testFailedJobShowsAMessage() async {
        let api = FakeAPI()
        api.jobFails = true
        let store = PlanStore(api: api, cache: .none)
        await store.build(IntakeAnswers(), pollEvery: .milliseconds(1))
        guard case .failed = store.generation else { return XCTFail("expected failure, got \(store.generation)") }
    }

    func testASlowBuildFailsThenTryAgainKeepsWaitingOnTheSameJob() async {
        let api = FakeAPI()
        api.jobsUntilDone = 4
        let store = PlanStore(api: api, cache: .none)
        await store.build(IntakeAnswers(), pollEvery: .milliseconds(1), timeout: .zero)
        guard case .failed = store.generation else { return XCTFail("expected failure, got \(store.generation)") }
        XCTAssertTrue(store.canRetryBuild)

        await store.retryBuild(pollEvery: .milliseconds(1), timeout: .seconds(10))
        XCTAssertEqual(store.generation, .ready(api.draft))
        XCTAssertEqual(api.calls.filter { $0 == "create" }.count, 1, "Try Again never sends the answers twice")
    }

    func testTryAgainAfterADeadJobSendsTheAnswersAgain() async {
        let api = FakeAPI()
        api.jobFails = true
        let store = PlanStore(api: api, cache: .none)
        await store.build(IntakeAnswers(), pollEvery: .milliseconds(1))
        guard case .failed = store.generation else { return XCTFail("expected failure, got \(store.generation)") }
        api.jobFails = false
        api.jobsUntilDone = 1
        await store.retryBuild(pollEvery: .milliseconds(1))
        XCTAssertEqual(store.generation, .ready(api.draft))
        XCTAssertEqual(api.calls.filter { $0 == "create" }.count, 2)
    }

    func testRetryAfterAFailedLogReusesTheIdempotencyKey() async {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        let session = api.draft.weeks[0].sessions[0]
        let request = CreateLogRequest(sessionId: session.id, status: .completed, durationMinutes: 45, rpe: 5)
        api.failNextLog = true
        api.logFailure = .server(status: 422, code: "invalid_request", message: "Check the time")
        let first = await store.log(request)
        XCTAssertFalse(first)
        XCTAssertEqual(store.errorMessage, "Check the time")
        let second = await store.log(request)
        XCTAssertTrue(second)
        XCTAssertEqual(api.logKeys.count, 2)
        XCTAssertEqual(api.logKeys[0], api.logKeys[1])
        // A new log of the same session after success gets a fresh key.
        _ = await store.log(request)
        XCTAssertNotEqual(api.logKeys[2], api.logKeys[1])
    }

    func testAWorkoutLoggedOfflineIsKeptAndSentLater() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: PlanCache(directory: dir))
        let session = api.draft.weeks[0].sessions[0]
        api.failNextLog = true
        api.logFailure = .offline
        let saved = await store.log(CreateLogRequest(sessionId: session.id, status: .completed, durationMinutes: 50, rpe: 6))
        XCTAssertTrue(saved, "an offline log is saved on the phone")
        XCTAssertEqual(store.pendingLogs.count, 1)
        XCTAssertTrue(store.isLogged(session.id))

        // The app closes and reopens: the log is still waiting, then sent with the same key.
        let reopened = PlanStore(api: api, cache: PlanCache(directory: dir))
        XCTAssertEqual(reopened.pendingLogs.count, 1)
        let sent = await reopened.flushPendingLogs()
        XCTAssertTrue(sent)
        XCTAssertTrue(reopened.pendingLogs.isEmpty)
        XCTAssertEqual(api.logKeys.count, 2)
        XCTAssertEqual(api.logKeys[0], api.logKeys[1], "resending is safe: same idempotency key")
        XCTAssertTrue(PlanStore(api: api, cache: PlanCache(directory: dir)).pendingLogs.isEmpty)
    }

    func testAnOfflineWorkoutSurvivesItsSessionBeingRebuilt() async {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        let session = api.draft.weeks[0].sessions[0]
        api.offline = true
        _ = await store.log(CreateLogRequest(sessionId: session.id, status: .completed, durationMinutes: 50, rpe: 6))
        XCTAssertEqual(store.pendingLogs.count, 1)

        api.offline = false
        api.goneSessions = [session.id]
        let sent = await store.flushPendingLogs()
        XCTAssertTrue(sent)
        XCTAssertTrue(store.pendingLogs.isEmpty)
        XCTAssertEqual(api.loggedRequests.count, 1)
        XCTAssertNil(api.loggedRequests[0].sessionId, "saved without the session that is gone")
        XCTAssertEqual(api.loggedRequests[0].durationMinutes, 50)
    }

    func testAWorkoutIsKeptWhenTheServerIsDownOrTheSessionExpired() async {
        for failure in [CoreAPIError.server(status: 503, code: "unavailable", message: "Try again"), .signedOut,
                        .server(status: 401, code: "unauthorized", message: "Invalid or expired token")] {
            let api = FakeAPI()
            let store = PlanStore(api: api, cache: .none)
            api.failNextLog = true
            api.logFailure = failure
            let saved = await store.log(CreateLogRequest(sessionId: nil, kind: "run", status: .completed, durationMinutes: 30, rpe: 4))
            XCTAssertTrue(saved)
            XCTAssertEqual(store.pendingLogs.count, 1, "\(failure)")
            api.failNextLog = true
            await store.flushPendingLogs()
            XCTAssertEqual(store.pendingLogs.count, 1, "still kept after another \(failure)")
            await store.flushPendingLogs()
            XCTAssertTrue(store.pendingLogs.isEmpty)
        }
    }

    func testARefusedOfflineWorkoutStaysUntilThePersonRemovesIt() async {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        api.offline = true
        _ = await store.log(CreateLogRequest(sessionId: nil, kind: "run", status: .completed, durationMinutes: 30, rpe: 4))
        api.offline = false
        api.failNextLog = true
        api.logFailure = .server(status: 422, code: "invalid_request", message: "Check the time")
        let sent = await store.flushPendingLogs()
        XCTAssertFalse(sent)
        XCTAssertEqual(store.pendingLogs.map(\.problem), ["Check the time"])
        store.removePendingLog(store.pendingLogs[0].key)
        XCTAssertTrue(store.pendingLogs.isEmpty)
    }

    func testPendingLogsSavedByAnOlderAppStillLoad() throws {
        let request = CreateLogRequest(sessionId: nil, kind: "run", status: .completed, durationMinutes: 30, rpe: 4)
        let data = try JSONEncoder().encode(PlanStore.PendingLog(key: "k", request: request))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("problem"), "same shape as before when nothing is wrong")
        XCTAssertNil(try JSONDecoder().decode(PlanStore.PendingLog.self, from: data).problem)
    }

    func testOlderWorkoutsLoadPageByPageToTheFirstOne() async {
        let api = FakeAPI()
        let now = Date()
        api.serverLogs = (0..<6).map { i in
            WorkoutLog(id: UUID(), planId: nil, sessionId: nil, completedAt: now.addingTimeInterval(Double(-i * 60) * 86_400),
                       status: .completed, kind: "run", durationMinutes: 30, rpe: 4, painFlag: false, notes: nil, load: 120)
        }
        let store = PlanStore(api: api, cache: .none)
        await store.refreshHistory()
        XCTAssertEqual(store.history.count, 4, "the last 26 weeks")
        await store.loadOlderHistory()
        XCTAssertFalse(store.reachedFirstWorkout)
        await store.loadOlderHistory()
        XCTAssertTrue(store.reachedFirstWorkout)
        XCTAssertEqual((store.history + store.olderHistory).map(\.id), api.serverLogs.map(\.id))
    }

    func testDeletingAWorkoutWaitsForTheServer() async {
        let api = FakeAPI()
        api.serverLogs = (0..<2).map { i in
            WorkoutLog(id: UUID(), planId: nil, sessionId: nil, completedAt: Date().addingTimeInterval(Double(-i) * 86_400),
                       status: .completed, kind: "run", durationMinutes: 30, rpe: 4, painFlag: false, notes: nil, load: 120)
        }
        let (first, second) = (api.serverLogs[0], api.serverLogs[1])
        let store = PlanStore(api: api, cache: .none)
        await store.refreshHistory()

        api.offline = true
        let offline = await store.deleteLog(first)
        XCTAssertFalse(offline)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(store.history.count, 2, "still there: the server has it")

        api.offline = false
        let deleted = await store.deleteLog(first)
        XCTAssertTrue(deleted)
        XCTAssertEqual(store.history.map(\.id), [second.id])

        // Deleted on another phone meanwhile: gone here too.
        api.serverLogs = []
        let gone = await store.deleteLog(second)
        XCTAssertTrue(gone)
        XCTAssertTrue(store.history.isEmpty)
    }

    func testOnlyUnsentWorkoutsAreBackedUp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = PlanCache(directory: dir)
        for name in ["fitness", "pending-logs"] {
            cache.save(["x"], name)
            cache.save(["y"], name)
        }
        func excluded(_ name: String) throws -> Bool? {
            try dir.appendingPathComponent("\(name).json").resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        }
        XCTAssertEqual(try excluded("fitness"), true)
        XCTAssertEqual(try excluded("pending-logs"), false)
    }

    func testDownloadingMyData() async throws {
        let api = FakeAPI()
        let profile = ProfileModel(api: api)
        let file = try await profile.exportData()
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try Data(contentsOf: file), Data("{}".utf8))
    }

    func testHidingAWorkoutFromFollowers() async {
        let api = FakeAPI()
        api.serverLogs = [WorkoutLog(id: UUID(), planId: nil, sessionId: nil, completedAt: Date(), status: .completed, kind: "run",
                                     durationMinutes: 30, rpe: 4, painFlag: false, notes: nil, load: 120, followersSee: true)]
        let store = PlanStore(api: api, cache: .none)
        await store.refreshHistory()
        await store.shareLog(store.history[0], on: false)
        XCTAssertEqual(store.history[0].followersSee, false)
        XCTAssertNil(store.changingLog)
    }

    func testSkippingSendsTheReason() async {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        api.activePlanId = api.draft.id
        await store.refresh()
        let session = api.draft.weeks[0].sessions[0]
        let skipped = await store.skip(session, reason: "travel")
        XCTAssertTrue(skipped)
        XCTAssertEqual(api.patches, [SessionPatch(status: .skipped, skipReason: "travel")])
    }

    func testOfflineKeepsTheCachedPlan() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: PlanCache(directory: dir))
        await store.build(IntakeAnswers(), pollEvery: .milliseconds(1))
        _ = await store.acceptDraft()

        api.offline = true
        let reopened = PlanStore(api: api, cache: PlanCache(directory: dir))
        XCTAssertEqual(reopened.activePlan?.id, api.draft.id, "cached plan shows before any network")
        await reopened.refresh()
        XCTAssertEqual(reopened.activePlan?.id, api.draft.id)
        XCTAssertNil(reopened.errorMessage)

        reopened.reset()
        XCTAssertNil(PlanStore(api: api, cache: PlanCache(directory: dir)).activePlan, "sign-out clears the cache")
    }

    func testAMoveTheServerRefusesReportsFailure() async {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        api.activePlanId = api.draft.id
        await store.refresh()
        let session = api.draft.weeks[0].sessions[0]
        let moved = await store.move(session, to: LocalDay(iso: "2026-12-08")!)
        XCTAssertFalse(moved, "no Moved banner for a refused move")
        XCTAssertEqual(store.errorMessage, "Sessions can only move within their week")
        let inWeek = await store.move(session, to: LocalDay(iso: "2026-12-02")!)
        XCTAssertTrue(inWeek)
    }

    private func summary(_ name: String, _ status: PlanStatus) -> PlanSummary {
        let start = LocalDay(iso: "2026-11-30")!
        return PlanSummary(id: UUID(), name: name, tier: "finisher", status: status, startDate: start,
                           endDate: start.adding(days: 83), raceDate: nil, goalType: "finish", targetSeconds: nil)
    }

    func testDeletingAPausedPlanRemovesItButTheActivePlanStays() async {
        let api = FakeAPI()
        let active = summary("Race plan", .active)
        let paused = summary("Training block", .paused)
        api.summaries = [active, paused]
        let store = PlanStore(api: api, cache: .none)
        await store.refresh()
        XCTAssertEqual(store.plans.map(\.id), [active.id, paused.id])

        let refused = await store.delete(active)
        XCTAssertFalse(refused, "the active plan is never deleted; switch first")
        XCTAssertEqual(api.deletedPlans, [])

        let ok = await store.delete(paused)
        XCTAssertTrue(ok)
        XCTAssertEqual(api.deletedPlans, [paused.id])
        XCTAssertEqual(store.plans.map(\.id), [active.id])
    }

    func testADeleteTheServerRefusesPutsThePlanBack() async {
        let api = FakeAPI()
        let paused = summary("Training block", .paused)
        api.summaries = [summary("Race plan", .active), paused]
        api.deleteFailure = .server(status: 409, code: "conflict", message: "Switch to another plan before deleting the active one")
        let store = PlanStore(api: api, cache: .none)
        await store.refresh()

        let ok = await store.delete(paused)
        XCTAssertFalse(ok)
        XCTAssertEqual(store.plans.count, 2)
        XCTAssertEqual(store.errorMessage, "Switch to another plan before deleting the active one")
    }

    func testPlansWithTheSameNameShowTheirDates() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let locale = Locale(identifier: "en_US")
        let block = summary("Training block", .paused)
        let text = PlansListSheet.detail(block, calendar: calendar, locale: locale)
        XCTAssertTrue(text.hasPrefix("Paused · "), text)
        XCTAssertTrue(text.contains("Nov 30"), text)
        XCTAssertTrue(text.contains("Feb 21, 2027"), text)
        XCTAssertTrue(text.hasSuffix("12 weeks"), text)

        var later = block
        later.startDate = LocalDay(iso: "2027-01-04")!
        later.endDate = later.startDate.adding(days: 55)
        XCTAssertNotEqual(PlansListSheet.detail(later, calendar: calendar, locale: locale), text)

        var race = summary("Race plan", .active)
        race.raceDate = LocalDay(iso: "2027-05-31")
        race.targetSeconds = 5400
        let raceText = PlansListSheet.detail(race, calendar: calendar, locale: locale)
        XCTAssertTrue(raceText.hasPrefix("Active · race May 31, 2027 · goal "), raceText)
    }

    func testWithoutAnAPIEverythingIsANoOp() async {
        let store = PlanStore(api: nil, cache: .none)
        XCTAssertFalse(store.isAvailable)
        await store.refresh()
        await store.build(IntakeAnswers())
        guard case .failed = store.generation else { return XCTFail("expected a not-configured message") }
    }

}
