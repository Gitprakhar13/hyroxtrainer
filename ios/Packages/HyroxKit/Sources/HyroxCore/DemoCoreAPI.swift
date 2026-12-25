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
    private var profile = Me(id: UUID(), isGuest: false, email: "alex.lee@example.com", isPrivate: false,
                             privacy: PrivacySettings(goal: "friends", predictedTime: "friends", adherence: "friends", workouts: "friends"),
                             avatarSeed: 7)
    /// Sample people, made on first use (see the Social extension).
    private var social: DemoSocial?
    private let today: LocalDay
    private let hasInvites: Bool
    /// How long a plan takes to build: a fifth of it waiting for the coach.
    private let buildSeconds: Double
    private var jobStarts: [UUID: Date] = [:]

    /// `plans`: how many plans the person already has (the first is active).
    /// `fullWorkout`: today is a five-exercise workout, as the usability KPIs
    /// measure. `invites`: a friend's invite is waiting. `history`: eight
    /// weeks of finished workouts, and a hard one today.
    public init(plans: Int = 0, today: LocalDay = .today, fullWorkout: Bool = false, invites: Bool = true,
                history: Bool = false, buildSeconds: Double = 0) {
        self.buildSeconds = buildSeconds
        self.today = today
        hasInvites = invites
        for i in 0..<plans {
            var tree = Self.makePlan(name: i == 0 ? "Race plan" : "Training block", status: i == 0 ? .active : .paused,
                                     raceInWeeks: i == 0 ? 8 : nil, today: today)
            if fullWorkout { Self.fillWorkout(in: &tree, on: today) }
            trees[tree.id] = tree
            if i == 0 { activeID = tree.id }
        }
        if history { addHistory() }
    }

    private func addHistory() {
        guard let id = activeID, var tree = trees[id] else { return }
        for p in tree.phases.indices {
            for w in tree.phases[p].weeks.indices {
                for i in tree.phases[p].weeks[w].sessions.indices where tree.phases[p].weeks[w].sessions[i].scheduledOn == today {
                    tree.phases[p].weeks[w].sessions[i].targetRpe = 7
                }
            }
        }
        trees[id] = tree
        let monday = tree.startDate
        func add(_ day: LocalDay, _ minutes: Int, _ effort: Int, _ kind: TrainingKind, session: UUID? = nil) {
            let log = WorkoutLog(id: UUID(), planId: id, sessionId: session, completedAt: day.date().addingTimeInterval(8 * 3600),
                                 status: .completed, kind: kind.rawValue, durationMinutes: minutes, rpe: effort, painFlag: false,
                                 notes: nil, load: minutes * effort, source: "manual", followersSee: true)
            logsByID[log.id] = log
        }
        for (week, minutes) in [44, 50, 48, 56, 61, 64, 49].enumerated() {
            let start = monday.adding(days: (week - 7) * 7)
            add(start, minutes, 4, .run)
            add(start.adding(days: 2), minutes, 7, .strength)
            add(start.adding(days: 4), minutes, 8, .stations)
        }
        for (i, session) in tree.weeks[0].sessions.filter({ $0.scheduledOn < today }).enumerated() {
            add(session.scheduledOn, 45, 4 + 2 * i, session.kind, session: session.id)
        }
    }

    /// Shorter and easier, as the server does it.
    public func ease(session id: UUID) async throws -> SuggestionAccepted {
        try locked {
            guard let plan = activeID, var tree = trees[plan] else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Not found") }
            for p in tree.phases.indices {
                for w in tree.phases[p].weeks.indices {
                    for i in tree.phases[p].weeks[w].sessions.indices where tree.phases[p].weeks[w].sessions[i].id == id {
                        tree.phases[p].weeks[w].sessions[i].targetMinutes = 40
                        tree.phases[p].weeks[w].sessions[i].targetRpe = 6
                        for b in tree.phases[p].weeks[w].sessions[i].blocks.indices {
                            if let sets = tree.phases[p].weeks[w].sessions[i].blocks[b].sets, sets > 1 {
                                tree.phases[p].weeks[w].sessions[i].blocks[b].sets = sets - 1
                            }
                        }
                    }
                }
            }
            trees[plan] = tree
            let job = UUID()
            jobs[job] = plan
            return SuggestionAccepted(jobId: job, suggestion: Suggestion(ruleId: "ME-ease", group: .safety, scope: .today,
                                                                         title: "Make today easier", reason: "", status: .applying))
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

    /// Already said yes to AI, so building a plan goes straight on.
    public func activeConsents() async throws -> [Consent] {
        [Consent(scope: AITerms.scope, policyVersion: AITerms.version)]
    }

    public func updateProfile(_ patch: ProfilePatch) async throws -> Me {
        locked {
            if patch.clearUsername { profile.username = nil } else if let tag = patch.username { profile.username = tag }
            if let name = patch.displayName { profile.displayName = name }
            if let source = patch.nameSource { profile.nameSource = source }
            if let isPrivate = patch.isPrivate {
                profile.isPrivate = isPrivate
                profile.visibilityChosen = true
            }
            if let seed = patch.avatarSeed { profile.avatarSeed = seed }
            if let p = patch.privacy {
                var merged = profile.privacy ?? PrivacySettings()
                merged.goal = p.goal ?? merged.goal
                merged.predictedTime = p.predictedTime ?? merged.predictedTime
                merged.adherence = p.adherence ?? merged.adherence
                merged.workouts = p.workouts ?? merged.workouts
                merged.imports = p.imports ?? merged.imports
                profile.privacy = merged
            }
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
            jobStarts[job] = .now
            return CreatePlanResponse(jobId: job, goalId: UUID())
        }
    }

    public func job(_ id: UUID) async throws -> JobStatus {
        try locked {
            guard let plan = jobs[id] else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Job not found") }
            if let start = jobStarts[id], Date.now.timeIntervalSince(start) < buildSeconds {
                let waiting = Date.now.timeIntervalSince(start) < buildSeconds / 5
                return JobStatus(id: id, kind: "plan.generate", status: waiting ? "queued" : "running", result: nil, error: nil)
            }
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

    /// Stores the time and a rough prediction at once (finish = 5 km pace
    /// over 8 km plus stations), so the Progress card can unlock in UI tests.
    public func setFiveK(plan id: UUID, seconds: Int) async throws -> JobQueued {
        try locked {
            guard var tree = trees[id] else { throw CoreAPIError.server(status: 404, code: "not_found", message: "Plan not found") }
            tree.benchmarks = PlanBenchmarks(fiveKmS: seconds)
            let run = (seconds / 5 + 10) * 8
            let stations = [270, 180, 270, 240, 285, 120, 300, 330]
            tree.prediction = Prediction(totalSeconds: run + stations.reduce(0, +) + 420, runSeconds: Array(repeating: run / 8, count: 8),
                                         stationSeconds: stations, roxzoneSeconds: 420, gapSeconds: nil, stationGapSeconds: nil)
            trees[id] = tree
            let job = UUID()
            jobs[job] = id
            return JobQueued(jobId: job)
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
                                 rpe: request.rpe, painFlag: request.painFlag, notes: request.notes, load: 0,
                                 source: "manual", followersSee: true)
            logsByID[log.id] = log
            logKeys[idempotencyKey] = log.id
            return log
        }
    }

    public func deleteLog(_ id: UUID) async throws {
        try locked {
            guard logsByID.removeValue(forKey: id) != nil else {
                throw CoreAPIError.server(status: 404, code: "not_found", message: "Log not found")
            }
        }
    }

    public func shareLog(_ id: UUID, on: Bool) async throws -> WorkoutLog {
        try locked {
            guard var log = logsByID[id] else {
                throw CoreAPIError.server(status: 404, code: "not_found", message: "Log not found")
            }
            log.followersSee = on
            logsByID[id] = log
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

    /// Gives `day` a typical workout: a warm-up, three moves and a cool-down.
    private static func fillWorkout(in tree: inout PlanTree, on day: LocalDay) {
        func block(_ position: Int, _ id: String, _ label: String, sets: Int? = nil, reps: Int? = nil, m: Int? = nil,
                   s: Int? = nil, kg: Double? = nil, effort: Int? = nil, notes: String? = nil) -> PlanBlock {
            PlanBlock(id: UUID(), position: position, exerciseId: id, label: label, sets: sets, reps: reps, distanceM: m,
                      durationS: s, loadKg: kg, targetPaceSKm: nil, targetRpe: effort, notes: notes)
        }
        for p in tree.phases.indices {
            for w in tree.phases[p].weeks.indices {
                guard let i = tree.phases[p].weeks[w].sessions.firstIndex(where: { $0.scheduledOn == day }) else { continue }
                tree.phases[p].weeks[w].sessions[i].title = "Strength and stations"
                tree.phases[p].weeks[w].sessions[i].kind = .strength
                tree.phases[p].weeks[w].sessions[i].blocks = [
                    block(1, "run", "Warm-up jog", s: 600, effort: 3),
                    block(2, "back_squat", "Back squat", sets: 4, reps: 8, kg: 40, notes: "Rest 90 s between sets"),
                    block(3, "sled_push", "Sled push", sets: 4, m: 25, effort: 7, notes: "Walk back after each round"),
                    block(4, "wall_balls", "Wall balls", sets: 3, reps: 15, kg: 6),
                    block(5, "mobility", "Cool-down stretch", s: 300, effort: 2),
                ]
                return
            }
        }
    }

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
// MARK: - Social (sample people for UI tests and previews)

extension DemoCoreAPI {
    /// Sam and Priya follow you back (training partners), Dan is private
    /// and not followed yet, Maya asked to follow you.
    static func sampleSocial(today: LocalDay) -> DemoSocial {
        func person(_ name: String, _ tag: String, following: FollowState, followsMe: FollowState, isPrivate: Bool = true) -> Person {
            Person(id: UUID(), username: tag, displayName: name, isPrivate: isPrivate, following: following, followsMe: followsMe)
        }
        let sam = person("Sam Rivera", "sam_rivera", following: .accepted, followsMe: .accepted)
        let priya = person("Priya Mehta", "priya_m", following: .accepted, followsMe: .accepted, isPrivate: false)
        let dan = person("Dan Torres", "dan_t", following: .none, followsMe: .none)
        let maya = person("Maya Okafor", "maya_o", following: .none, followsMe: .pending)
        let now = Date()
        let feed = [
            FeedItem(id: UUID(), user: sam, completedAt: now.addingTimeInterval(-2 * 3600), kind: "stations",
                     durationMinutes: 48, sessionTitle: "Sled push and wall balls",
                     reactions: ReactionState(reactions: [.init(emoji: .fire, count: 2), .init(emoji: .muscle, count: 1)])),
            FeedItem(id: UUID(), user: priya, completedAt: now.addingTimeInterval(-26 * 3600), kind: "run",
                     durationMinutes: 42, distanceM: 8000, sessionTitle: "Tempo run",
                     reactions: ReactionState(reactions: [.init(emoji: .clap, count: 4), .init(emoji: .party, count: 1)])),
            FeedItem(id: UUID(), user: sam, completedAt: now.addingTimeInterval(-50 * 3600), kind: "strength",
                     durationMinutes: 55, sessionTitle: "Lower body strength",
                     reactions: ReactionState(reactions: [.init(emoji: .muscle, count: 1)])),
        ]
        let invite = TrainInvite(id: UUID(), role: .partner, with: priya, title: "Compromised run",
                                 startsAt: Calendar.current.date(bySettingHour: 18, minute: 0, second: 0,
                                                                 of: today.adding(days: 2).date()) ?? now,
                                 place: "Gym on 5th")
        return DemoSocial(people: [sam, priya, dan, maya], feed: feed, invites: [invite],
                          weeks: [sam.id: .init(planned: 5, done: 4), priya.id: .init(planned: 4, done: 2)])
    }

    private func socialState<T>(_ body: (inout DemoSocial) throws -> T) rethrows -> T {
        try locked {
            if social == nil {
                social = Self.sampleSocial(today: today)
                if !hasInvites { social?.invites = [] }
            }
            return try body(&social!)
        }
    }

    public func searchPeople(_ query: String) async throws -> [Person] {
        let q = query.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        return socialState { s in
            s.people.filter { ($0.displayName ?? "").lowercased().contains(q) || ($0.username ?? "").lowercased().hasPrefix(q) }
        }
    }

    public func person(_ id: UUID) async throws -> PersonProfile {
        try socialState { s in
            guard let p = s.people.first(where: { $0.id == id }) else {
                throw CoreAPIError.server(status: 404, code: "not_found", message: "Person not found")
            }
            let sees = p.following == .accepted
            return PersonProfile(person: p, followersCount: 12, followingCount: 9, canTrainTogether: p.isPartner,
                                 goal: sees ? .init(type: "target", targetSeconds: 85 * 60, raceDate: today.adding(days: 60),
                                                    format: "doubles", division: "open", planName: "Race plan") : nil,
                                 week: sees ? s.weeks[id] : nil,
                                 workouts: sees ? s.feed.filter { $0.user.id == id } : nil,
                                 visible: .init(goal: sees, adherence: sees, workouts: sees))
        }
    }

    public func follow(_ id: UUID) async throws -> Person {
        socialState { s in
            guard let i = s.people.firstIndex(where: { $0.id == id }) else { return Person(id: id) }
            s.people[i].following = s.people[i].isPrivate ? .pending : .accepted
            return s.people[i]
        }
    }

    public func unfollow(_ id: UUID) async throws {
        socialState { s in
            if let i = s.people.firstIndex(where: { $0.id == id }) { s.people[i].following = .none }
        }
    }

    public func followRequests() async throws -> [Person] { socialState { s in s.people.filter { $0.followsMe == .pending } } }

    public func answerFollowRequest(_ id: UUID, accept: Bool) async throws {
        socialState { s in
            if let i = s.people.firstIndex(where: { $0.id == id }) { s.people[i].followsMe = accept ? .accepted : .none }
        }
    }

    public func followers() async throws -> [Person] { socialState { s in s.people.filter { $0.followsMe == .accepted } } }
    public func following() async throws -> [Person] { socialState { s in s.people.filter { $0.following == .accepted } } }
    public func partners() async throws -> [Person] { socialState { s in s.people.filter(\.isPartner) } }

    public func removeFollower(_ id: UUID) async throws {
        socialState { s in
            if let i = s.people.firstIndex(where: { $0.id == id }) { s.people[i].followsMe = .none }
        }
    }

    public func block(_ id: UUID) async throws {
        socialState { s in
            if let p = s.people.first(where: { $0.id == id }) { s.blocked.append(p) }
            s.people.removeAll { $0.id == id }
            s.feed.removeAll { $0.user.id == id }
            s.invites.removeAll { $0.with?.id == id }
        }
    }

    public func unblock(_ id: UUID) async throws {
        socialState { s in
            if let p = s.blocked.first(where: { $0.id == id }) {
                var back = p
                back.following = .none
                back.followsMe = .none
                s.people.append(back)
            }
            s.blocked.removeAll { $0.id == id }
        }
    }

    public func blocked() async throws -> [Person] { socialState { s in s.blocked } }

    public func report(_ id: UUID, reason: ReportReason, details: String?) async throws {}

    public func feed(before: Date?) async throws -> FeedPage {
        socialState { s in
            let visible = Set(s.people.filter { $0.following == .accepted }.map(\.id))
            return FeedPage(items: s.feed.filter { visible.contains($0.user.id) })
        }
    }

    public func react(_ logID: UUID, with reaction: Reaction?) async throws -> ReactionState {
        socialState { s in
            guard let i = s.feed.firstIndex(where: { $0.id == logID }) else { return ReactionState() }
            s.feed[i].reactions = s.feed[i].reactions.setting(reaction)
            return s.feed[i].reactions
        }
    }

    public func mute(_ id: UUID, on: Bool) async throws -> Person {
        socialState { s in
            guard let i = s.people.firstIndex(where: { $0.id == id }) else { return Person(id: id, muted: on) }
            s.people[i].muted = on
            for j in s.feed.indices where s.feed[j].user.id == id { s.feed[j].user.muted = on }
            return s.people[i]
        }
    }

    public func trainInvites() async throws -> [TrainInvite] {
        socialState { s in s.invites.filter { $0.status == .pending || $0.status == .accepted } }
    }

    public func sendTrainInvite(_ invite: NewTrainInvite) async throws -> TrainInvite {
        socialState { s in
            let sent = TrainInvite(id: UUID(), role: .host, with: s.people.first { $0.id == invite.partnerId },
                                   title: invite.title ?? "Train together", startsAt: invite.startsAt,
                                   place: invite.place, note: invite.note, sessionId: invite.sessionId)
            s.invites.append(sent)
            return sent
        }
    }

    public func answer(invite id: UUID, _ answer: InviteAnswer) async throws -> TrainInvite {
        try socialState { s in
            guard let i = s.invites.firstIndex(where: { $0.id == id }) else {
                throw CoreAPIError.server(status: 404, code: "not_found", message: "Invite not found")
            }
            s.invites[i].status = switch answer { case .accept: .accepted; case .decline: .declined; case .cancel: .cancelled }
            return s.invites[i]
        }
    }
}

/// The demo's people, feed and invites.
struct DemoSocial {
    var people: [Person]
    var feed: [FeedItem]
    var invites: [TrainInvite]
    var weeks: [UUID: PersonProfile.Week]
    var blocked: [Person] = []
}

public extension DemoCoreAPI {
    /// A short race simulation, for the Watch app's screens.
    static func race(on day: LocalDay) -> PlannedSession {
        func block(_ i: Int, _ id: String?, _ label: String, reps: Int? = nil, m: Int? = nil, s: Int? = nil, kg: Double? = nil) -> PlanBlock {
            PlanBlock(id: UUID(), position: i, exerciseId: id, label: label, sets: nil, reps: reps, distanceM: m,
                      durationS: s, loadKg: kg, targetPaceSKm: nil, targetRpe: nil, notes: nil)
        }
        return PlannedSession(
            id: UUID(), scheduledOn: day, type: "hyrox_sim", kind: .stations, title: "Half race simulation", targetMinutes: 50,
            targetRpe: 7, isKey: true, source: "generated", status: .planned, rationale: nil,
            blocks: [
                block(1, "mobility", "Warm-up", s: 300),
                block(2, "run", "Run 1", m: 1000), block(3, "skierg", "SkiErg", m: 1000),
                block(4, "run", "Run 2", m: 1000), block(5, "sled_push", "Sled push", m: 50, kg: 152),
                block(6, "run", "Run 3", m: 1000), block(7, "wall_balls", "Wall balls", reps: 50, kg: 6),
            ])
    }

    /// Counted sets, a weighted set for each side, a hold and an easy run:
    /// the workout screens for steps that end in different ways.
    static func strength(on day: LocalDay) -> PlannedSession {
        func block(_ i: Int, _ id: String, _ label: String, sets: Int? = nil, reps: Int? = nil, s: Int? = nil, kg: Double? = nil,
                   effort: Double? = nil) -> PlanBlock {
            PlanBlock(id: UUID(), position: i, exerciseId: id, label: label, sets: sets, reps: reps, distanceM: nil,
                      durationS: s, loadKg: kg, targetPaceSKm: nil, targetRpe: effort, notes: nil)
        }
        return PlannedSession(
            id: UUID(), scheduledOn: day, type: "strength", kind: .strength, title: "Full body strength", targetMinutes: 50,
            targetRpe: 6, isKey: true, source: "generated", status: .planned, rationale: nil,
            blocks: [
                block(1, "goblet_squat", "Goblet squat", sets: 3, reps: 30, kg: 16),
                block(2, "split_squat", "Split squat", sets: 2, reps: 10, kg: 12),
                block(3, "plank", "Plank", sets: 3, s: 45),
                block(4, "run", "Easy run", s: 1200, effort: 3),
            ])
    }
}
#endif
