import Foundation
import HyroxCore
import Observation

/// The person's own plan: active plan, Today, plan creation and logging.
/// Shows the last copy it saw while offline (a JSON cache), and refreshes
/// from the Core API whenever it can. The sample plan is used until there
/// is an active plan.
@MainActor
@Observable
public final class PlanStore {
    public enum Generation: Equatable {
        case idle
        case building
        /// A draft to preview and accept.
        case ready(PlanTree)
        case failed(String)
    }

    /// Where a build is, as far as the server says.
    public enum BuildStage: Equatable, Sendable {
        /// The answers are on their way to the server.
        case sending
        /// The server has them; the coach hasn't started.
        case waiting
        /// The coach is writing the plan.
        case writing
    }

    /// A build under way or a draft not yet looked at, kept on the phone so
    /// it is picked up again if the app is closed meanwhile.
    struct PendingBuild: Codable, Equatable {
        var jobId: UUID
        var started: Date
    }

    public private(set) var activePlan: PlanTree?
    public private(set) var today: Today?
    public private(set) var plans: [PlanSummary] = []
    /// Logs for the week on screen, for the done marks.
    public private(set) var weekLogs: [WorkoutLog] = []
    /// Logs waiting to reach the server (saved on the phone, sent when back online).
    public private(set) var pendingLogs: [PendingLog] = []
    /// Logged workouts, newest first (the last 26 weeks), for History.
    public private(set) var history: [WorkoutLog] = []
    /// Why sessions were skipped, as picked on this phone. The server keeps
    /// the reason with the session too.
    public private(set) var skipReasons: [UUID: String] = [:]
    public private(set) var generation: Generation = .idle
    public private(set) var isLoading = false
    public var errorMessage: String?

    private let api: (any CoreAPI)?
    /// The plan questions the person closed partway, to carry on with.
    public private(set) var intakeDraft: IntakeDraft?
    private let cache: PlanCache
    /// Idempotency keys for logs not yet confirmed, by session, so a retry
    /// after a dropped connection never logs twice.
    @ObservationIgnored private var pendingLogKeys: [UUID: String] = [:]
    @ObservationIgnored private var lastPlanFetch: Date?
    /// The build the questions are waiting on; nil once they close.
    @ObservationIgnored private var currentBuild: UUID?
    /// How often an abandoned build is checked before archiving its draft.
    @ObservationIgnored var abandonedPollEvery: Duration = .seconds(2)
    /// The answers and job of the last build, for Try Again.
    @ObservationIgnored private var lastAnswers: IntakeAnswers?
    @ObservationIgnored private var waitingJob: UUID?
    public private(set) var buildStarted: Date?
    public private(set) var buildStage: BuildStage = .sending
    /// The key of answers the server may not have, so sending them again
    /// after a dropped connection never builds two plans.
    @ObservationIgnored private var unconfirmedKey: String?
    /// How many failed checks in a row end a build (about 20 seconds).
    private static let patience = 20

    public init(api: (any CoreAPI)?, cache: PlanCache = PlanCache()) {
        self.api = api
        self.cache = cache
        activePlan = cache.load(PlanTree.self, "active-plan")
        today = cache.load(Today.self, "today")
        history = cache.load([WorkoutLog].self, "history") ?? []
        weekLogs = cache.load([WorkoutLog].self, "week-logs") ?? []
        pendingLogs = cache.load([PendingLog].self, "pending-logs") ?? []
        skipReasons = cache.load([UUID: String].self, "skip-reasons") ?? [:]
        intakeDraft = cache.load(IntakeDraft.self, "intake-draft")
    }

    /// A workout log saved on the phone until the server confirms it. The
    /// idempotency key makes resending safe.
    public struct PendingLog: Codable, Equatable, Sendable {
        public var key: String
        public var request: CreateLogRequest
        /// Why the server refused it, when it did. It is kept (and tried
        /// again) until it is saved or the person removes it.
        public var problem: String?

        public init(key: String, request: CreateLogRequest, problem: String? = nil) {
            self.key = key
            self.request = request
            self.problem = problem
        }
    }

    /// Logged, on the server or still waiting to send. Whenever it was done:
    /// a session can be done on another day than the one it's planned for.
    public func isLogged(_ sessionId: UUID) -> Bool {
        weekLogs.contains { $0.sessionId == sessionId }
            || (today?.logs.contains { $0.sessionId == sessionId } ?? false)
            || pendingLogs.contains { $0.request.sessionId == sessionId }
            || history.contains { $0.sessionId == sessionId }
    }

    /// When this week's workouts were finished, sent or not.
    var loggedAt: [Date] { weekLogs.map(\.completedAt) + pendingLogs.map(\.request.completedAt) }

    /// How a planned session went. One done more than once stays done: a
    /// finished log counts before a partial one, then the newest.
    public func log(of sessionId: UUID) -> WorkoutLog? {
        let logs = [today?.logs ?? [], weekLogs, history].flatMap { $0.filter { $0.sessionId == sessionId } }
        let best = LogStatus.allCases.first { status in logs.contains { $0.status == status } }
        return logs.filter { $0.status == best }.max { $0.completedAt < $1.completedAt }
    }

    private enum SendResult: Equatable {
        case saved
        /// No connection, no session, or the server is having trouble.
        case later
        case refused(String)
    }

    /// Sends one log. A workout whose planned session is gone (the plan was
    /// rebuilt or deleted meanwhile) is saved without the session.
    private func send(_ request: CreateLogRequest, key: String, api: any CoreAPI) async -> SendResult {
        do {
            _ = try await api.log(request, idempotencyKey: key)
            await putBackIfSkipped(request, api: api)
            return .saved
        } catch CoreAPIError.server(status: 404, _, _) where request.sessionId != nil {
            return await send(request.withoutSession(), key: key, api: api)
        } catch CoreAPIError.server(let status, _, let message) where [400, 409, 413, 422].contains(status) {
            return .refused(message)
        } catch CoreAPIError.decoding {
            return .saved // It answered 2xx: the log is stored, only the reply was unreadable.
        } catch {
            return .later
        }
    }

    /// Doing a skipped session puts it back in the plan, so it counts toward
    /// its week. The workout is saved either way.
    private func putBackIfSkipped(_ request: CreateLogRequest, api: any CoreAPI) async {
        guard request.status != .skipped, let id = request.sessionId, let plan = activePlan,
              plan.weeks.contains(where: { $0.sessions.contains { $0.id == id && $0.status == .skipped } }),
              (try? await api.update(session: id, SessionPatch(status: .planned))) != nil else { return }
        skipReasons[id] = nil
        cache.save(skipReasons, "skip-reasons")
        if let fresh = try? await api.plan(plan.id) { setActive(fresh) }
    }

    /// Send any logs saved on the phone. Returns true if something was sent.
    /// A log leaves the phone only once the server has it.
    @discardableResult
    public func flushPendingLogs() async -> Bool {
        guard let api, !pendingLogs.isEmpty else { return false }
        var sent = false
        for pending in pendingLogs {
            let result = await send(pending.request, key: pending.key, api: api)
            if result == .later { break }
            if result == .saved {
                pendingLogs.removeAll { $0.key == pending.key }
                sent = true
            } else if case .refused(let message) = result, let i = pendingLogs.firstIndex(where: { $0.key == pending.key }) {
                pendingLogs[i].problem = message
            }
            cache.save(pendingLogs, "pending-logs")
        }
        return sent
    }

    /// The person gives up on a workout the server refuses to save.
    public func removePendingLog(_ key: String) {
        pendingLogs.removeAll { $0.key == key }
        cache.save(pendingLogs, "pending-logs")
    }

    /// Workouts from before `history`, loaded on request.
    public private(set) var olderHistory: [WorkoutLog] = []
    public private(set) var isLoadingOlder = false
    /// The server said there is nothing older.
    public private(set) var reachedFirstWorkout = false

    /// The next page of workouts from before the ones already loaded.
    public func loadOlderHistory() async {
        guard let api, !isLoadingOlder, !reachedFirstWorkout, let last = olderHistory.last ?? history.last else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await api.logs(after: last.id)
            let known = Set((history + olderHistory).map(\.id))
            olderHistory += page.logs.filter { !known.contains($0.id) }
            reachedFirstWorkout = page.nextCursor == nil
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    /// The workout being deleted, hidden or shown.
    public private(set) var changingLog: UUID?

    /// Delete a workout for good. It leaves the phone once the server has
    /// deleted it. Returns false, with errorMessage set, when it couldn't.
    @discardableResult
    public func deleteLog(_ log: WorkoutLog) async -> Bool {
        guard let api, changingLog == nil else { return false }
        changingLog = log.id
        errorMessage = nil
        defer { changingLog = nil }
        do {
            try await api.deleteLog(log.id)
        } catch CoreAPIError.server(status: 404, _, _) {
            // Already deleted on another phone.
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
            return false
        }
        history.removeAll { $0.id == log.id }
        olderHistory.removeAll { $0.id == log.id }
        weekLogs.removeAll { $0.id == log.id }
        today?.logs.removeAll { $0.id == log.id }
        cache.save(history, "history")
        cache.save(weekLogs, "week-logs")
        if let today { cache.save(today, "today") }
        await refresh()
        return true
    }

    /// Show one workout to followers, or hide it from them.
    public func shareLog(_ log: WorkoutLog, on: Bool) async {
        guard let api, changingLog == nil else { return }
        changingLog = log.id
        errorMessage = nil
        defer { changingLog = nil }
        do {
            let updated = try await api.shareLog(log.id, on: on)
            if let i = history.firstIndex(where: { $0.id == log.id }) { history[i] = updated }
            if let i = olderHistory.firstIndex(where: { $0.id == log.id }) { olderHistory[i] = updated }
            cache.save(history, "history")
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    /// Reload workout history from the server; keeps the cached copy offline.
    public func refreshHistory(until day: LocalDay = .today) async {
        guard let api else { return }
        do {
            let logs = try await api.logs(from: day.adding(days: -182), to: day)
            history = logs // Newest first, in the order older pages continue from.
            let recent = Set(logs.map(\.id))
            olderHistory.removeAll { recent.contains($0.id) }
            cache.save(history, "history")
        } catch CoreAPIError.offline, CoreAPIError.signedOut {
            // Cached copy stays on screen.
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    public var isAvailable: Bool { api != nil }
    public var hasOwnPlan: Bool { activePlan != nil }

    /// Refresh Today and the active plan. Quietly keeps the cached copy when offline.
    /// `planChanged`: the server just changed the plan, so the copy on the
    /// phone is old however recent it is.
    public func refresh(day: LocalDay = .today, planChanged: Bool = false) async {
        guard let api else { return }
        // Stays old until a reload gets through, also if this one is offline.
        if planChanged { lastPlanFetch = nil }
        isLoading = true
        defer { isLoading = false }
        await flushPendingLogs()
        do {
            let fresh = try await api.today(day)
            today = fresh
            cache.save(fresh, "today")
            if let planId = fresh.plan?.id {
                if activePlan?.id != planId || activePlan == nil || isStale {
                    let plan = try await api.plan(planId)
                    setActive(plan)
                }
            } else {
                setActive(nil)
            }
            if let week = activePlan?.week(for: day) {
                weekLogs = try await api.logs(from: week.startDate, to: week.startDate.adding(days: 6))
            } else {
                weekLogs = []
            }
            cache.save(weekLogs, "week-logs")
            plans = try await api.plans()
            errorMessage = nil
        } catch CoreAPIError.offline, CoreAPIError.signedOut {
            // Cached copy stays on screen.
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    private var isStale: Bool { (lastPlanFetch.map { Date.now.timeIntervalSince($0) > 300 }) ?? true }

    private func setActive(_ plan: PlanTree?) {
        activePlan = plan
        lastPlanFetch = plan == nil ? nil : .now
        if let plan { cache.save(plan, "active-plan") } else { cache.remove("active-plan") }
    }

    // MARK: - Building a plan

    /// Send the intake, then poll the job until the draft is ready
    /// (usually under a minute; Gemini plans can take longer). It carries on
    /// when its page is closed, and `resumeBuild` picks it up after the app
    /// was closed.
    /// Every way out ends in a draft or `.failed`, never an endless spinner:
    /// a dead or failed job fails at once, and a job still running at the
    /// deadline fails with Try Again, which keeps polling that same job
    /// instead of sending the answers a second time.
    public func build(_ answers: IntakeAnswers, pollEvery: Duration = .seconds(1), timeout: Duration = .seconds(150)) async {
        await send(answers, key: UUID().uuidString, pollEvery: pollEvery, timeout: timeout)
    }

    private func send(_ answers: IntakeAnswers, key: String, pollEvery: Duration, timeout: Duration) async {
        guard let api else { generation = .failed(CoreAPIError.notConfigured.message); return }
        lastAnswers = answers
        waitingJob = nil
        unconfirmedKey = key
        let id = begin(.sending, since: .now)
        do {
            let request = answers.request()
            // Injuries and limits are health data: record the consent first.
            if request.constraints != nil || request.athlete != nil {
                try await api.grantConsent("health_data", policyVersion: "v1")
            }
            let created = try await api.createPlan(request, idempotencyKey: key)
            if currentBuild == id {
                unconfirmedKey = nil
                waitingJob = created.jobId
                buildStage = .waiting
                cache.save(PendingBuild(jobId: created.jobId, started: buildStarted ?? .now), "pending-build")
            }
            await poll(created.jobId, build: id, api: api, pollEvery: pollEvery, timeout: timeout)
        } catch {
            guard currentBuild == id else { return }
            generation = .failed((error as? CoreAPIError)?.message ?? error.localizedDescription)
        }
    }

    private func begin(_ stage: BuildStage, since started: Date) -> UUID {
        let id = UUID()
        currentBuild = id
        buildStage = stage
        buildStarted = started
        generation = .building
        return id
    }

    /// Try Again after a failed build: keep waiting on a job that was still
    /// running, else send the same answers again.
    public func retryBuild(pollEvery: Duration = .seconds(1), timeout: Duration = .seconds(150)) async {
        guard let api else { return }
        if let job = waitingJob {
            let id = begin(.waiting, since: .now)
            await poll(job, build: id, api: api, pollEvery: pollEvery, timeout: timeout)
        } else if let answers = lastAnswers {
            await send(answers, key: unconfirmedKey ?? UUID().uuidString, pollEvery: pollEvery, timeout: timeout)
        }
    }

    /// The app was closed during a build, or before its draft was looked at:
    /// carry on with it. Does nothing when there is none.
    @discardableResult
    public func resumeBuild(pollEvery: Duration = .seconds(1), timeout: Duration = .seconds(150)) -> Task<Void, Never>? {
        guard let api, generation == .idle, let saved = cache.load(PendingBuild.self, "pending-build") else { return nil }
        lastAnswers = intakeDraft?.toSend
        waitingJob = saved.jobId
        let id = begin(.waiting, since: saved.started)
        return Task { await poll(saved.jobId, build: id, api: api, pollEvery: pollEvery, timeout: timeout) }
    }

    /// The build is over: started, thrown away or failed for good.
    private func forgetBuild() {
        waitingJob = nil
        unconfirmedKey = nil
        cache.remove("pending-build")
    }

    /// The draft was started or deleted from My Plans: nothing left to show.
    private func draftSettled(_ planId: UUID) {
        guard case .ready(let draft) = generation, draft.id == planId else { return }
        forgetBuild()
        generation = .idle
    }

    /// Whether Try Again has something to retry.
    public var canRetryBuild: Bool { waitingJob != nil || lastAnswers != nil }

    /// Building, ready to look at, or failed with something to retry.
    public var isBuildUnderWay: Bool {
        switch generation {
        case .idle: false
        case .building, .ready: true
        case .failed: canRetryBuild
        }
    }

    private func poll(_ jobId: UUID, build id: UUID, api: any CoreAPI, pollEvery: Duration, timeout: Duration) async {
        // Closing the questions (discardDraft) ends this build: it stops
        // polling, never shows its draft, and archives one that still lands.
        var abandoned: Bool { currentBuild != id }
        // Wall-clock deadline, so time the app spent suspended counts too.
        let parts = timeout.components
        let deadline = Date.now.addingTimeInterval(Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
        var misses = 0
        while true {
            if abandoned { return await archiveWhenDone(jobId, api: api) }
            do {
                let job = try await api.job(jobId)
                misses = 0
                if abandoned { return await archiveWhenDone(jobId, api: api, job: job) }
                if job.isFinished {
                    guard job.succeeded, let planId = job.result?.planId else {
                        forgetBuild()
                        generation = .failed("Your coach couldn't build this plan. Try again, or change an answer.")
                        return
                    }
                    let draft = try await api.plan(planId)
                    if abandoned { _ = try? await api.archive(plan: planId); return }
                    waitingJob = nil
                    if draft.status == .draft {
                        generation = .ready(draft)
                    } else {
                        // Picked up again after it was started elsewhere.
                        forgetBuild()
                        generation = .idle
                    }
                    return
                }
                buildStage = job.status == "running" ? .writing : .waiting
                // Only after a real answer: a plan that got ready while the
                // app was asleep is shown, however long that was.
                if Date.now > deadline {
                    generation = .failed("Building your plan is taking longer than usual. Try again to keep waiting.")
                    return
                }
            } catch {
                if abandoned { continue }
                misses += 1
                if Self.isGone(error) {
                    forgetBuild()
                    generation = .failed("Your coach couldn't build this plan. Try again, or change an answer.")
                    return
                }
                guard Self.mayPass(error), misses < Self.patience else {
                    generation = .failed((error as? CoreAPIError)?.message ?? error.localizedDescription)
                    return
                }
            }
            try? await Task.sleep(for: pollEvery)
        }
    }

    /// A dropped connection (iOS cuts it when the app goes to the
    /// background), a session still loading or a server hiccup.
    private static func mayPass(_ error: any Error) -> Bool {
        switch error as? CoreAPIError {
        case .offline, .signedOut: true
        case .server(let status, _, _): status == 429 || status >= 500
        default: false
        }
    }

    /// The server no longer has the job or its plan.
    private static func isGone(_ error: any Error) -> Bool {
        if case .server(status: 404, _, _) = error as? CoreAPIError { return true }
        return false
    }

    /// Edit Answers after a failed build: back to the questions.
    public func editAnswersAfterFailure() {
        guard case .failed = generation else { return }
        // A slow build that still lands later is archived, not shown.
        if let job = waitingJob, let api { Task { await archiveWhenDone(job, api: api) } }
        forgetBuild()
        generation = .idle
    }

    /// An abandoned build: keep polling quietly (a little while) and archive
    /// its draft, so it never comes back when the questions open again.
    private func archiveWhenDone(_ jobId: UUID, api: any CoreAPI, job first: JobStatus? = nil,
                                 attempts: Int = 30) async {
        var job = first
        for _ in 0..<attempts {
            if job == nil || job?.isFinished == false {
                try? await Task.sleep(for: abandonedPollEvery)
                job = try? await api.job(jobId)
            }
            guard let done = job, done.isFinished else { continue }
            if done.succeeded, let planId = done.result?.planId { _ = try? await api.archive(plan: planId) }
            return
        }
    }

    /// Accept the previewed draft: it becomes the active plan.
    public func acceptDraft() async -> Bool {
        guard let api, case .ready(let draft) = generation else { return false }
        do {
            setActive(try await api.accept(plan: draft.id))
            generation = .idle
            forgetBuild()
            intakeDraft = nil
            cache.remove("intake-draft")
            await refresh()
            return true
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
            return false
        }
    }

    /// Close the questions or go back from the preview: stop any build in
    /// progress and archive its draft on the server. The answers stay
    /// (`intakeDraft`), so the questions open where they were left.
    public func discardDraft() {
        currentBuild = nil
        // While building, the polling loop archives the draft itself; after a
        // timed-out build nothing is polling, so archive that job here.
        if case .failed = generation, let job = waitingJob, let api { Task { await archiveWhenDone(job, api: api) } }
        forgetBuild()
        lastAnswers = nil
        if case .ready(let draft) = generation, let api {
            Task { _ = try? await api.archive(plan: draft.id) }
        }
        generation = .idle
    }

    /// Remembers the answers so far, on this phone only.
    public func keepIntake(_ draft: IntakeDraft) {
        intakeDraft = draft
        cache.save(draft, "intake-draft")
    }

    // MARK: - Plans

    public func switchTo(_ plan: PlanSummary) async {
        guard let api else { return }
        do {
            setActive(plan.status == .draft ? try await api.accept(plan: plan.id) : try await api.activate(plan: plan.id))
            draftSettled(plan.id)
            await refresh()
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    /// Saves a 5 km time on the active plan and waits (up to `timeout`) for
    /// the engine to recompute the prediction, then reloads the plan.
    /// Returns false when it could not be saved (errorMessage says why).
    @discardableResult
    public func setFiveK(seconds: Int, pollEvery: Duration = .milliseconds(700), timeout: Duration = .seconds(20)) async -> Bool {
        guard let api, let plan = activePlan else { return false }
        do {
            let queued = try await api.setFiveK(plan: plan.id, seconds: seconds)
            let clock = ContinuousClock()
            let deadline = clock.now + timeout
            while clock.now < deadline {
                let job = try await api.job(queued.jobId)
                if job.isFinished {
                    guard job.succeeded else {
                        errorMessage = "That time couldn't be saved. Try again."
                        return false
                    }
                    break
                }
                try await Task.sleep(for: pollEvery)
            }
            setActive(try await api.plan(plan.id))
            errorMessage = nil
            return true
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
            return false
        }
    }

    /// Deletes a plan that is not the active one (switch first). It leaves
    /// the list at once and comes back if the server refuses. Returns false
    /// when it was not deleted (errorMessage says why).
    @discardableResult
    public func delete(_ plan: PlanSummary) async -> Bool {
        guard let api, plan.status != .active else { return false }
        let before = plans
        plans.removeAll { $0.id == plan.id }
        do {
            try await api.delete(plan: plan.id)
            draftSettled(plan.id)
            return true
        } catch {
            plans = before
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
            return false
        }
    }

    // MARK: - Sessions and logs

    /// Returns false when the server refused it (errorMessage says why).
    @discardableResult
    public func skip(_ session: PlannedSession, reason: String? = nil) async -> Bool {
        let skipping = session.status != .skipped
        let previousReason = skipReasons[session.id]
        skipReasons[session.id] = skipping ? reason : nil
        cache.save(skipReasons, "skip-reasons")
        let ok = await patch(session, SessionPatch(status: skipping ? .skipped : .planned,
                                                      skipReason: skipping ? reason : nil))
        if !ok {
            skipReasons[session.id] = previousReason
            cache.save(skipReasons, "skip-reasons")
        }
        return ok
    }

    /// Returns false when the server refused the move (errorMessage says why).
    @discardableResult
    public func move(_ session: PlannedSession, to day: LocalDay) async -> Bool {
        await patch(session, SessionPatch(scheduledOn: day))
    }

    private func patch(_ session: PlannedSession, _ patch: SessionPatch) async -> Bool {
        guard let api, let plan = activePlan else { return false }
        do {
            _ = try await api.update(session: session.id, patch)
        } catch {
            errorMessage = (error as? CoreAPIError)?.message ?? error.localizedDescription
            return false
        }
        // The change is saved; a failed reload only means stale screens.
        if let fresh = try? await api.plan(plan.id) { setActive(fresh) }
        await refresh()
        return true
    }

    /// Log a session. Returns true once the server has it, or once it is
    /// saved on the phone to send later (no connection, like a basement gym,
    /// or a server that is down).
    /// `idempotencyKey` pins the key, as for Health workouts (by their id),
    /// so logging the same workout again does nothing.
    public func log(_ request: CreateLogRequest, idempotencyKey: String? = nil) async -> Bool {
        guard let api else { return false }
        let slot = request.sessionId ?? UUID()
        let key = idempotencyKey ?? pendingLogKeys[slot] ?? UUID().uuidString
        pendingLogKeys[slot] = key
        switch await send(request, key: key, api: api) {
        case .saved:
            pendingLogKeys[slot] = nil
            await refresh()
            await refreshHistory()
            return true
        case .later:
            pendingLogKeys[slot] = nil
            if !pendingLogs.contains(where: { $0.key == key }) {
                pendingLogs.append(PendingLog(key: key, request: request))
                cache.save(pendingLogs, "pending-logs")
            }
            errorMessage = nil
            return true
        case .refused(let message):
            // The form stays open with the reason, so it can be corrected.
            errorMessage = message
            return false
        }
    }

    /// Signed out: forget the person's plan on this device.
    public func reset() {
        activePlan = nil
        today = nil
        plans = []
        weekLogs = []
        history = []
        olderHistory = []
        reachedFirstWorkout = false
        pendingLogs = []
        generation = .idle
        currentBuild = nil
        waitingJob = nil
        unconfirmedKey = nil
        lastAnswers = nil
        pendingLogKeys = [:]
        skipReasons = [:]
        intakeDraft = nil
        lastPlanFetch = nil
        cache.clear()
    }

    /// Sessions of the active plan's week that holds the day.
    public func week(for day: LocalDay = .today) -> PlanWeek? {
        activePlan?.week(for: day)
    }
}

/// Last-seen API responses as JSON files in Application Support, so the
/// app opens offline straight into the person's plan.
public struct PlanCache: Sendable {
    private let directory: URL?

    public init(directory: URL? = PlanCache.defaultDirectory) {
        self.directory = directory
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    /// nil: keep nothing (previews, tests).
    public static let none = PlanCache(directory: nil)

    public static var defaultDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PlanCache", isDirectory: true)
    }

    public func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let url = directory?.appendingPathComponent("\(name).json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(T.self, from: data)
    }

    public func save<T: Encodable>(_ value: T, _ name: String) {
        guard let url = directory?.appendingPathComponent("\(name).json"),
              let data = try? Self.encoder.encode(value) else { return }
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try? data.write(to: url, options: .atomic)
        #endif
        // Copies of what the server has (health numbers too) stay out of
        // iCloud backups. Workouts it doesn't have yet are the only copy, so
        // those are backed up. Set after each write: writing replaces the file.
        if name != "pending-logs" {
            var file = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? file.setResourceValues(values)
        }
    }

    public func remove(_ name: String) {
        guard let url = directory?.appendingPathComponent("\(name).json") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public func clear() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
