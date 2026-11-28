import XCTest
@testable import AppFeature
@testable import HyroxCore

/// Scripted Core API: answers from small hand-built values.
final class FakeAPI: CoreAPI, @unchecked Sendable {
    var jobsUntilDone = 2
    var jobFails = false
    var offline = false
    var activePlanId: UUID?
    let draft: PlanTree
    private(set) var logKeys: [String] = []
    private(set) var calls: [String] = []
    var failNextLog = false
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

    func me() async throws -> Me { fatalError() }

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

    func plans() async throws -> [PlanSummary] { try check(); return [] }

    func plan(_ id: UUID) async throws -> PlanTree {
        try check()
        var p = draft
        if id == activePlanId { p.status = .active }
        return p
    }

    func accept(plan id: UUID) async throws -> PlanTree {
        try check(); calls.append("accept")
        activePlanId = id
        var p = draft
        p.status = .active
        return p
    }

    func activate(plan id: UUID) async throws -> PlanTree { try await accept(plan: id) }
    func archive(plan id: UUID) async throws -> PlanTree { fatalError() }
    func update(session id: UUID, _ patch: SessionPatch) async throws -> PlannedSession { fatalError() }

    func today(_ day: LocalDay) async throws -> Today {
        try check()
        let plan = activePlanId.map { TodayPlan(id: $0, name: "Race plan", raceDate: nil, targetSeconds: nil, daysToRace: nil) }
        return Today(date: day, plan: plan, week: nil, sessions: plan == nil ? [] : draft.weeks[0].sessions, nextSession: nil, logs: [])
    }

    func log(_ request: CreateLogRequest, idempotencyKey: String) async throws -> WorkoutLog {
        try check()
        logKeys.append(idempotencyKey)
        if failNextLog { failNextLog = false; throw logFailure }
        return WorkoutLog(id: UUID(), planId: activePlanId, sessionId: request.sessionId, completedAt: request.completedAt,
                          status: request.status, kind: "run", durationMinutes: request.durationMinutes, rpe: request.rpe,
                          painFlag: request.painFlag, notes: request.notes, load: 0)
    }

    func logs(from: LocalDay, to: LocalDay) async throws -> [WorkoutLog] { try check(); return [] }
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

    func testFailedJobShowsAMessage() async {
        let api = FakeAPI()
        api.jobFails = true
        let store = PlanStore(api: api, cache: .none)
        await store.build(IntakeAnswers(), pollEvery: .milliseconds(1))
        guard case .failed = store.generation else { return XCTFail("expected failure, got \(store.generation)") }
    }

    func testRetryAfterAFailedLogReusesTheIdempotencyKey() async {
        let api = FakeAPI()
        let store = PlanStore(api: api, cache: .none)
        let session = api.draft.weeks[0].sessions[0]
        let request = CreateLogRequest(sessionId: session.id, status: .completed, durationMinutes: 45, rpe: 5)
        api.failNextLog = true
        let first = await store.log(request)
        XCTAssertFalse(first)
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

    func testWithoutAnAPIEverythingIsANoOp() async {
        let store = PlanStore(api: nil, cache: .none)
        XCTAssertFalse(store.isAvailable)
        await store.refresh()
        await store.build(IntakeAnswers())
        guard case .failed = store.generation else { return XCTFail("expected a not-configured message") }
    }
}
