#if DEBUG
import Foundation

/// An in-memory Core API for UI tests (launch argument `-uiTest`). It
/// builds plans on the spot, keeps one active plan, and supports moving,
/// skipping and logging, so the app's screens can be driven without a
/// network or a real account. Debug builds only.
public final class DemoCoreAPI: CoreAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var trees: [UUID: PlanTree] = [:]
    private var jobs: [UUID: UUID] = [:]
    private var logsByID: [UUID: WorkoutLog] = [:]
    private var logKeys: [String: UUID] = [:]
    private var activeID: UUID?
    private var profile = Me(id: UUID(), isGuest: false, email: "alex.lee@example.com")
    private let today: LocalDay

    /// `plans`: how many plans the person already has (the first is active).
    public init(plans: Int = 0, today: LocalDay = .today) {
        self.today = today
        for i in 0..<plans {
            let tree = Self.makePlan(name: i == 0 ? "Race plan" : "Training block", status: i == 0 ? .active : .paused,
                                     raceInWeeks: i == 0 ? 8 : nil, today: today)
            trees[tree.id] = tree
            if i == 0 { activeID = tree.id }
        }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    public func me() async throws -> Me {
        locked {
            var me = profile
            me.activePlanId = activeID
            return me
        }
    }

    public func updateProfile(_ patch: ProfilePatch) async throws -> Me {
        locked {
            if patch.clearUsername { profile.username = nil } else if let tag = patch.username { profile.username = tag }
            if let name = patch.displayName { profile.displayName = name }
            if let source = patch.nameSource { profile.nameSource = source }
            return profile
        }
    }

    public func deleteAccount() async throws {
        locked {
            trees = [:]
            jobs = [:]
            logsByID = [:]
            logKeys = [:]
            activeID = nil
        }
    }

    public func createPlan(_ request: CreatePlanRequest, idempotencyKey: String) async throws -> CreatePlanResponse {
        locked {
            let weeks = request.goal.raceDate.map { max(2, (today.days(until: $0) + 6) / 7) } ?? 12
            var tree = Self.makePlan(name: request.name ?? "Training block", status: .draft, raceInWeeks: nil,
                                     today: today, weeks: weeks, perWeek: request.daysPerWeek ?? 4)
            if let race = request.goal.raceDate { tree.goal?.raceDate = race }
            tree.goal?.type = request.goal.type
            tree.goal?.targetSeconds = request.goal.targetSeconds
            trees[tree.id] = tree
            let job = UUID()
            jobs[job] = tree.id
            return CreatePlanResponse(jobId: job, goalId: UUID())
        }
    }

    public func job(_ id: UUID) async throws -> JobStatus {
        try locked {
            guard let plan = jobs[id] else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Job not found") }
            return JobStatus(id: id, kind: "plan.generate", status: "succeeded",
                             result: .init(planId: plan, generator: "template"), error: nil)
        }
    }

    public func plans() async throws -> [PlanSummary] {
        locked {
            trees.values
                .filter { $0.status != .archived }
                .sorted { ($0.status == .active ? 0 : 1, $0.name) < ($1.status == .active ? 0 : 1, $1.name) }
                .map { PlanSummary(id: $0.id, name: $0.name, tier: $0.tier, status: $0.status, startDate: $0.startDate,
                                   endDate: $0.endDate, raceDate: $0.goal?.raceDate, goalType: $0.goal?.type,
                                   targetSeconds: $0.goal?.targetSeconds) }
        }
    }

    public func plan(_ id: UUID) async throws -> PlanTree {
        try locked {
            guard let tree = trees[id] else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Plan not found") }
            return tree
        }
    }

    public func accept(plan id: UUID) async throws -> PlanTree { try locked { try makeActive(id) } }
    public func activate(plan id: UUID) async throws -> PlanTree { try locked { try makeActive(id) } }

    public func archive(plan id: UUID) async throws -> PlanTree {
        try locked {
            guard var tree = trees[id] else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Plan not found") }
            tree.status = .archived
            trees[id] = tree
            if activeID == id { activeID = nil }
            return tree
        }
    }

    public func delete(plan id: UUID) async throws {
        try locked {
            guard let tree = trees[id] else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Plan not found") }
            guard tree.status != .active else {
                throw CoreAPIError.server(status: 409, code: "conflict", message: "Switch to another plan before deleting the active one")
            }
            trees[id] = nil
        }
    }

    private func makeActive(_ id: UUID) throws -> PlanTree {
        guard trees[id] != nil else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Plan not found") }
        for key in trees.keys where trees[key]?.status == .active { trees[key]?.status = .paused }
        trees[id]?.status = .active
        activeID = id
        return trees[id]!
    }

    public func update(session id: UUID, _ patch: SessionPatch) async throws -> PlannedSession {
        try locked {
            for (planID, tree) in trees {
                var tree = tree
                for p in tree.phases.indices {
                    for w in tree.phases[p].weeks.indices {
                        guard let s = tree.phases[p].weeks[w].sessions.firstIndex(where: { $0.id == id }) else { continue }
                        if let status = patch.status { tree.phases[p].weeks[w].sessions[s].status = status }
                        if let day = patch.scheduledOn {
                            // Same rules as the server: inside the session's week, on a free day.
                            let week = tree.phases[p].weeks[w]
                            guard week.startDate <= day, day <= week.startDate.adding(days: 6) else {
                                throw CoreAPIError.server(status: 422, code: "invalid_request",
                                                          message: "A session can only move within its own week.")
                            }
                            guard !week.sessions.contains(where: { $0.id != id && $0.scheduledOn == day && $0.status == .planned }) else {
                                throw CoreAPIError.server(status: 409, code: "conflict", message: "Something is already planned that day.")
                            }
                            tree.phases[p].weeks[w].sessions[s].scheduledOn = day
                        }
                        tree.phases[p].weeks[w].sessions.sort { $0.scheduledOn < $1.scheduledOn }
                        trees[planID] = tree
                        return tree.phases[p].weeks[w].sessions.first { $0.id == id }!
                    }
                }
            }
            throw CoreAPIError.server(status: 404, code: "not_found", message: "Session not found")
        }
    }

    public func today(_ day: LocalDay) async throws -> Today {
        locked {
            guard let id = activeID, let tree = trees[id] else {
                return Today(date: day, plan: nil, week: nil, sessions: [], nextSession: nil, logs: [])
            }
            let week = tree.week(for: day)
            let sessions = week?.sessions.filter { $0.scheduledOn == day && $0.status != .removed } ?? []
            let next = tree.weeks.flatMap(\.sessions).first { $0.scheduledOn > day && $0.status == .planned }
            let race = tree.goal?.raceDate
            return Today(
                date: day,
                plan: TodayPlan(id: tree.id, name: tree.name, raceDate: race, targetSeconds: tree.goal?.targetSeconds,
                                daysToRace: race.map { day.days(until: $0) }),
                week: week.map { TodayWeek(number: $0.number, phase: tree.phase(ofWeek: $0.number)?.type ?? "base",
                                           startDate: $0.startDate, isDeload: $0.isDeload) },
                sessions: sessions, nextSession: next,
                logs: logsByID.values.filter { log in sessions.contains { $0.id == log.sessionId } })
        }
    }

    public func log(_ request: CreateLogRequest, idempotencyKey: String) async throws -> WorkoutLog {
        locked {
            if let id = logKeys[idempotencyKey], let log = logsByID[id] { return log }
            let log = WorkoutLog(id: UUID(), planId: activeID, sessionId: request.sessionId, completedAt: request.completedAt,
                                 status: request.status, kind: request.kind ?? "run", durationMinutes: request.durationMinutes,
                                 rpe: request.rpe, painFlag: request.painFlag, notes: request.notes, load: 0)
            logsByID[log.id] = log
            logKeys[idempotencyKey] = log.id
            return log
        }
    }

    public func logs(from: LocalDay, to: LocalDay) async throws -> [WorkoutLog] {
        locked {
            logsByID.values.filter { from <= LocalDay($0.completedAt) && LocalDay($0.completedAt) <= to }
                .sorted { $0.completedAt > $1.completedAt }
        }
    }

    // MARK: - Building a plan

    /// Weeks from this week's Monday, sessions on Mon, Wed, Fri and Sat
    /// plus today, so Today always has a session to start.
    static func makePlan(name: String, status: PlanStatus, raceInWeeks: Int?, today: LocalDay,
                         weeks: Int = 8, perWeek: Int = 4) -> PlanTree {
        let cal = Calendar(identifier: .iso8601)
        let date = today.date(calendar: cal)
        let monday = LocalDay(cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)) ?? date, calendar: cal)
        let todayOffset = monday.days(until: today)
        let total = raceInWeeks ?? weeks
        let templates: [(String, TrainingKind, String, [(String, String)])] = [
            ("Easy run", .run, "easy_run", [("run", "Easy run")]),
            ("Strength: legs", .strength, "strength", [("back_squat", "Back squat"), ("romanian_deadlift", "Romanian deadlift")]),
            ("Station work", .stations, "stations", [("sled_push", "Sled push"), ("wall_balls", "Wall balls"), ("row", "Row")]),
            ("Long run", .run, "long_run", [("run", "Long run")]),
        ]
        var offsets = Array([0, 2, 4, 5].prefix(perWeek))
        var phases: [PlanPhase] = []
        var allWeeks: [PlanWeek] = []
        for n in 1...total {
            let start = monday.adding(days: (n - 1) * 7)
            var days = offsets
            if n == 1, (0..<7).contains(todayOffset), !days.contains(todayOffset) { days.append(todayOffset) }
            let sessions = days.sorted().enumerated().map { i, offset -> PlannedSession in
                let t = templates[i % templates.count]
                let blocks = t.3.enumerated().map { j, b in
                    PlanBlock(id: UUID(), position: j + 1, exerciseId: b.0, label: b.1, sets: b.0 == "run" ? nil : 3,
                              reps: b.0 == "run" ? nil : 10, distanceM: b.0 == "run" ? 5000 : nil, durationS: nil,
                              loadKg: nil, targetPaceSKm: b.0 == "run" ? 330 : nil, targetRpe: 6, notes: nil)
                }
                return PlannedSession(id: UUID(), scheduledOn: start.adding(days: offset), type: t.2, kind: t.1, title: t.0,
                                      targetMinutes: 50, targetRpe: 6, isKey: t.2 == "long_run", source: "generated",
                                      status: .planned, rationale: "Builds the base you need for race day.", blocks: blocks)
            }
            allWeeks.append(PlanWeek(id: UUID(), number: n, startDate: start, plannedLoad: 200 + n * 10,
                                     isDeload: n % 4 == 0, sessions: sessions))
        }
        offsets = []
        let split = max(1, total / 2)
        phases.append(PlanPhase(id: UUID(), position: 1, type: "base", firstWeek: 1, lastWeek: split, focus: nil,
                                weeks: Array(allWeeks.prefix(split))))
        if total > split {
            phases.append(PlanPhase(id: UUID(), position: 2, type: "build", firstWeek: split + 1, lastWeek: total, focus: nil,
                                    weeks: Array(allWeeks.dropFirst(split))))
        }
        let race = raceInWeeks.map { monday.adding(days: $0 * 7 - 1) }
        return PlanTree(id: UUID(), name: name, tier: "racer", status: status, startDate: monday,
                        endDate: monday.adding(days: total * 7 - 1), currentVersion: 1, generator: "template",
                        goal: Goal(raceDate: race, format: "singles", division: "open", weightClass: "men",
                                   type: race == nil ? "finish" : "target", targetSeconds: race == nil ? nil : 90 * 60),
                        targets: nil, prediction: nil, phases: phases)
    }
}
#endif
