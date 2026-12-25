import Foundation
import HyroxCore

/// What the iPhone tells the Watch: the sessions around today, so the Watch
/// can run them with the phone out of reach.
public struct WatchSchedule: Codable, Equatable, Sendable {
    /// Whose plan it is. Nil when nobody is signed in.
    public var accountId: UUID?
    /// Sessions from `daysBack` ago to `daysAhead`, by day. Skipped ones too:
    /// they can still be done.
    public var sessions: [PlannedSession]
    public var doneIds: Set<UUID>
    /// The colours picked on the iPhone (ColorTheme). Nil from an older app.
    public var theme: String?

    public static let daysBack = 7
    public static let daysAhead = 7

    public init(accountId: UUID?, sessions: [PlannedSession] = [], doneIds: Set<UUID> = [], theme: String? = nil) {
        self.accountId = accountId
        self.sessions = sessions
        self.doneIds = doneIds
        self.theme = theme
    }

    /// Picks the days the Watch needs out of the whole plan.
    public init(accountId: UUID, plan: PlanTree?, today: LocalDay, calendar: Calendar = .current,
                isDone: (UUID) -> Bool) {
        let from = today.adding(days: -Self.daysBack, calendar: calendar)
        let to = today.adding(days: Self.daysAhead, calendar: calendar)
        let near = (plan?.weeks ?? []).flatMap(\.sessions)
            .filter { $0.status != .removed && $0.kind != .rest && $0.scheduledOn >= from && $0.scheduledOn <= to }
            .sorted { $0.scheduledOn < $1.scheduledOn }
        self.init(accountId: accountId, sessions: near, doneIds: Set(near.map(\.id).filter(isDone)))
    }

    /// What the Watch's first screen shows.
    public enum Today: Equatable, Sendable {
        case signedOut
        /// Today's session to do. The first one left when there are two.
        case session(PlannedSession)
        /// Everything planned today is done.
        case done(next: PlannedSession?)
        case rest(next: PlannedSession?)
    }

    public func today(_ day: LocalDay) -> Today {
        guard accountId != nil else { return .signedOut }
        let planned = sessions.filter { $0.scheduledOn == day && $0.status == .planned }
        if let open = planned.first(where: { !doneIds.contains($0.id) }) { return .session(open) }
        let next = sessions.first { $0.scheduledOn > day && $0.status == .planned && !doneIds.contains($0.id) }
        return planned.isEmpty ? .rest(next: next) : .done(next: next)
    }

    /// Every other workout that can be started: today's and later ones in
    /// order, and earlier ones, newest first.
    public func others(_ day: LocalDay) -> (upcoming: [PlannedSession], earlier: [PlannedSession]) {
        var shown: UUID?
        if case .session(let session) = today(day) { shown = session.id }
        let rest = sessions.filter { $0.id != shown }
        return (rest.filter { $0.scheduledOn >= day }, rest.filter { $0.scheduledOn < day }.reversed())
    }
}

/// A workout done on the Watch, on its way to the iPhone, which logs it.
public struct WatchWorkout: Codable, Equatable, Sendable, Identifiable {
    /// Apple Health's id for the workout when it was saved there, so the
    /// log can't be made twice.
    public var id: UUID
    public var accountId: UUID
    public var request: CreateLogRequest

    public init(id: UUID, accountId: UUID, request: CreateLogRequest) {
        self.id = id
        self.accountId = accountId
        self.request = request
    }

    /// A finished clock as a workout to log. `rpe` is how it felt.
    public init(id: UUID, accountId: UUID, clock: WorkoutClock, rpe: Int, hurt: Bool,
                averageHeartRate: Double? = nil, distanceMeters: Double? = nil) {
        let end = clock.pausedAt ?? .now
        self.init(id: id, accountId: accountId, request: CreateLogRequest(
            sessionId: clock.plan.session?.id, completedAt: end, kind: clock.plan.kind.rawValue, 
            // Ended early, it counts as part done, as on the iPhone.
            status: clock.partsDone < clock.plan.parts.count ? .partial : .completed,
            durationMinutes: min(600, max(1, Int((clock.elapsed(at: end) / 60).rounded()))), rpe: rpe, painFlag: hurt,
            avgHr: averageHeartRate.map { Int($0.rounded()) },
            distanceM: distanceMeters.flatMap { $0 > 0 ? Int($0.rounded()) : nil },
            // No source: like a workout timed on the iPhone, it is one the
            // person did in the app, not an import from Apple Health.
            blockResults: clock.results))
    }

    /// The same key the iPhone uses for workouts read from Apple Health.
    public var idempotencyKey: String { "hk-\(id.uuidString.lowercased())" }
}

/// Packs values into the dictionaries WatchConnectivity carries.
public enum WatchMessage {
    static let scheduleKey = "schedule"
    static let workoutKey = "workout"

    public static func pack(_ schedule: WatchSchedule) throws -> [String: Any] {
        [scheduleKey: try JSONEncoder().encode(schedule)]
    }

    public static func pack(_ workout: WatchWorkout) throws -> [String: Any] {
        [workoutKey: try JSONEncoder().encode(workout)]
    }

    public static func schedule(in message: [String: Any]) -> WatchSchedule? {
        (message[scheduleKey] as? Data).flatMap { try? JSONDecoder().decode(WatchSchedule.self, from: $0) }
    }

    public static func workout(in message: [String: Any]) -> WatchWorkout? {
        (message[workoutKey] as? Data).flatMap { try? JSONDecoder().decode(WatchWorkout.self, from: $0) }
    }
}
