import Foundation

// Swift mirrors of api/openapi.yaml. Keys are snake_case on the wire and
// camelCase here (the client converts). Keep in step with the spec.

/// A calendar day with no time zone, as the API sends it: "2026-11-30".
public struct LocalDay: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let iso: String

    public init?(iso: String) {
        guard LocalDay.parse(iso) != nil else { return nil }
        self.iso = iso
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        iso = String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    public static var today: LocalDay { LocalDay(.now) }

    /// Midnight of this day in the given calendar's time zone.
    public func date(calendar: Calendar = .current) -> Date {
        let (y, m, d) = LocalDay.parse(iso) ?? (1970, 1, 1)
        return calendar.date(from: DateComponents(year: y, month: m, day: d)) ?? .distantPast
    }

    public func adding(days: Int, calendar: Calendar = .current) -> LocalDay {
        LocalDay(calendar.date(byAdding: .day, value: days, to: date(calendar: calendar)) ?? date(calendar: calendar), calendar: calendar)
    }

    public func days(until other: LocalDay, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: date(calendar: calendar), to: other.date(calendar: calendar)).day ?? 0
    }

    /// "Mon", "Tue", ...
    public func weekdayShort(calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE"
        return f.string(from: date(calendar: calendar))
    }

    public var description: String { iso }

    public static func < (a: LocalDay, b: LocalDay) -> Bool { a.iso < b.iso }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let day = LocalDay(iso: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a YYYY-MM-DD date: \(raw)"))
        }
        self = day
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(iso)
    }

    private static func parse(_ s: String) -> (Int, Int, Int)? {
        let parts = s.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        return (y, m, d)
    }
}

// MARK: - Account and jobs

public struct Me: Decodable, Equatable, Sendable {
    public var id: UUID
    public var isGuest: Bool
    public var email: String?
    public var username: String?
    public var displayName: String?
    /// Where displayName came from: provider, username, device or custom.
    public var nameSource: String?
    /// Set when the person picked an account photo (GET /v1/me/photo).
    public var photoUpdatedAt: Date?
    /// Seed of the drawn avatar shown when there is no photo (AvatarArt).
    public var avatarSeed: Int?
    public var activePlanId: UUID?
    /// Social: followers need approval. Off by default. Older servers leave it out.
    public var isPrivate: Bool?
    /// What followers see (goal, predicted_time, adherence, workouts).
    public var privacy: PrivacySettings?
    /// The server can end the Sign in with Apple connection on Delete
    /// Account. Older servers leave it out.
    public var appleRevocation: Bool?
    /// The person has picked a public or private profile. Older servers
    /// leave it out.
    public var visibilityChosen: Bool?

    public init(id: UUID, isGuest: Bool, email: String? = nil, username: String? = nil, displayName: String? = nil,
                nameSource: String? = nil, photoUpdatedAt: Date? = nil, activePlanId: UUID? = nil,
                isPrivate: Bool? = nil, privacy: PrivacySettings? = nil, avatarSeed: Int? = nil) {
        self.isPrivate = isPrivate
        self.privacy = privacy
        self.avatarSeed = avatarSeed
        self.id = id
        self.isGuest = isGuest
        self.email = email
        self.username = username
        self.displayName = displayName
        self.nameSource = nameSource
        self.photoUpdatedAt = photoUpdatedAt
        self.activePlanId = activePlanId
    }
}

/// Something the person agreed to (GET /v1/me/consents).
public struct Consent: Decodable, Equatable, Sendable {
    public var scope: String
    public var policyVersion: String

    public init(scope: String, policyVersion: String) {
        self.scope = scope
        self.policyVersion = policyVersion
    }
}

/// PATCH /v1/me. Email is not here on purpose: it can never change.
/// A nil field is left as it is; `clearUsername` removes the tag.
public struct ProfilePatch: Encodable, Equatable, Sendable {
    public var username: String?
    public var clearUsername = false
    public var displayName: String?
    public var nameSource: String?
    /// Social privacy; nil fields are left as they are.
    public var isPrivate: Bool?
    public var privacy: PrivacySettings?
    /// A new seed for the drawn avatar ("Shuffle").
    public var avatarSeed: Int?

    public init(username: String? = nil, clearUsername: Bool = false, displayName: String? = nil, nameSource: String? = nil,
                isPrivate: Bool? = nil, privacy: PrivacySettings? = nil, avatarSeed: Int? = nil) {
        self.avatarSeed = avatarSeed
        self.isPrivate = isPrivate
        self.privacy = privacy
        self.username = username
        self.clearUsername = clearUsername
        self.displayName = displayName
        self.nameSource = nameSource
    }

    enum CodingKeys: String, CodingKey { case username, displayName, nameSource, isPrivate, privacy, avatarSeed }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if clearUsername { try c.encodeNil(forKey: .username) } else { try c.encodeIfPresent(username, forKey: .username) }
        try c.encodeIfPresent(displayName, forKey: .displayName)
        try c.encodeIfPresent(nameSource, forKey: .nameSource)
        try c.encodeIfPresent(isPrivate, forKey: .isPrivate)
        try c.encodeIfPresent(privacy, forKey: .privacy)
        try c.encodeIfPresent(avatarSeed, forKey: .avatarSeed)
    }
}

public struct JobStatus: Decodable, Equatable, Sendable {
    public struct Result: Decodable, Equatable, Sendable {
        public var planId: UUID?
        public var generator: String?
    }

    public var id: UUID
    public var kind: String
    public var status: String
    public var result: Result?
    public var error: String?

    public var isFinished: Bool { ["succeeded", "failed", "dead"].contains(status) }
    public var succeeded: Bool { status == "succeeded" }
}

public struct CreatePlanResponse: Decodable, Equatable, Sendable {
    public var jobId: UUID
    public var goalId: UUID
}

// MARK: - Plans

public enum PlanStatus: String, Codable, Sendable {
    case draft, active, paused, archived
}

public struct PlanSummary: Decodable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var tier: String
    public var status: PlanStatus
    public var startDate: LocalDay
    public var endDate: LocalDay
    public var raceDate: LocalDay?
    public var goalType: String?
    public var targetSeconds: Int?
}

public struct Goal: Codable, Equatable, Sendable {
    public var raceDate: LocalDay?
    public var format: String
    public var division: String
    public var weightClass: String
    public var type: String
    public var targetSeconds: Int?
}

public struct SegmentTargets: Codable, Equatable, Sendable {
    public var runSeconds: [Int]
    public var stationSeconds: [Int]
    public var roxzoneSeconds: Int
    public var splitSource: String
}

public struct Prediction: Codable, Equatable, Sendable {
    public var totalSeconds: Int
    public var runSeconds: [Int]
    public var stationSeconds: [Int]
    public var roxzoneSeconds: Int
    /// Predicted minus goal. Positive means time to find.
    public var gapSeconds: Int?
    public var stationGapSeconds: [Int]?
}

public struct PlanBenchmarks: Codable, Equatable, Sendable {
    public var oneKmS: Int?
    public var fiveKmS: Int?
    public init(oneKmS: Int? = nil, fiveKmS: Int? = nil) { self.oneKmS = oneKmS; self.fiveKmS = fiveKmS }
}

/// POST /v1/plans/:id/benchmarks answer: a job to poll.
public struct JobQueued: Decodable, Equatable, Sendable {
    public var jobId: UUID
}

public enum SessionStatus: String, Codable, Sendable {
    case planned, skipped, removed
}

public struct PlanBlock: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var position: Int
    public var exerciseId: String?
    public var label: String
    public var sets: Int?
    public var reps: Int?
    public var distanceM: Int?
    public var durationS: Int?
    public var loadKg: Double?
    public var targetPaceSKm: Int?
    public var targetRpe: Int?
    public var notes: String?

    /// "4 x 1000 m at 4:35 per km", "3 x 10 at 40 kg", "20 min", in plain words.
    public var detail: String {
        var parts: [String] = []
        let dose: String? = {
            if let distanceM { return distanceM >= 1000 && distanceM % 100 == 0
                ? String(format: "%g km", Double(distanceM) / 1000) : "\(distanceM) m" }
            if let reps { return "\(reps)" }
            if let durationS { return durationS >= 60 ? "\(durationS / 60) minutes" : "\(durationS) seconds" }
            return nil
        }()
        if let dose { parts.append(sets.map { $0 > 1 ? "\($0) x \(dose)" : dose } ?? dose) }
        if let targetPaceSKm { parts.append("at \(Pace.format(targetPaceSKm)) per km") }
        if let loadKg, loadKg > 0 { parts.append(String(format: "%g kg", loadKg)) }
        if let targetRpe, targetPaceSKm == nil { parts.append("· \(Effort.label(targetRpe).lowercased())") }
        return parts.joined(separator: " ")
    }
}

public struct PlannedSession: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var scheduledOn: LocalDay
    public var type: String
    public var kind: TrainingKind
    public var title: String
    public var targetMinutes: Int
    public var targetRpe: Int?
    public var isKey: Bool
    public var source: String
    public var status: SessionStatus
    public var rationale: String?
    public var blocks: [PlanBlock]
    /// Why it was skipped. Missing on older servers.
    public var skipReason: String? = nil

    /// One line for a list row: the first two blocks.
    public var summary: String {
        blocks.prefix(2).map { [$0.label, $0.detail].filter { !$0.isEmpty }.joined(separator: " ") }
            .joined(separator: " · ")
    }
}

public struct PlanWeek: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var number: Int
    public var startDate: LocalDay
    public var plannedLoad: Int
    public var isDeload: Bool
    public var sessions: [PlannedSession]
}

public struct PlanPhase: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var position: Int
    public var type: String
    public var firstWeek: Int
    public var lastWeek: Int
    public var focus: String?
    public var weeks: [PlanWeek]

    public var name: String { type.prefix(1).uppercased() + type.dropFirst() }
}

public struct PlanTree: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var tier: String
    public var status: PlanStatus
    public var startDate: LocalDay
    public var endDate: LocalDay
    public var currentVersion: Int
    public var generator: String
    public var goal: Goal?
    public var targets: SegmentTargets?
    public var prediction: Prediction?
    /// The benchmarks the plan uses, such as a 5 km time added later.
    public var benchmarks: PlanBenchmarks? = nil
    public var phases: [PlanPhase]

    public var weeks: [PlanWeek] { phases.flatMap(\.weeks) }

    /// The week that holds the day, else the first week (before the start)
    /// or the last (after the end).
    public func week(for day: LocalDay) -> PlanWeek? {
        let all = weeks
        return all.last { $0.startDate <= day } ?? all.first
    }

    public func phase(ofWeek number: Int) -> PlanPhase? {
        phases.first { (number >= $0.firstWeek) && (number <= $0.lastWeek) }
    }
}

// MARK: - Today and logs

public struct TodayPlan: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var raceDate: LocalDay?
    public var targetSeconds: Int?
    public var daysToRace: Int?
}

public struct TodayWeek: Codable, Equatable, Sendable {
    public var number: Int
    public var phase: String
    public var startDate: LocalDay
    public var isDeload: Bool
}

public enum LogStatus: String, Codable, CaseIterable, Sendable {
    case completed, partial, skipped

    public var label: String {
        switch self {
        case .completed: "Done"
        case .partial: "Part of it"
        case .skipped: "Skipped"
        }
    }
}

public struct WorkoutLog: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var planId: UUID?
    public var sessionId: UUID?
    public var completedAt: Date
    public var status: LogStatus
    public var kind: String
    public var durationMinutes: Int?
    public var rpe: Int?
    public var painFlag: Bool
    public var notes: String?
    public var load: Int
    /// manual, or healthkit for an import. Missing in older saved copies.
    public var source: String?
    /// Whether followers can see this workout. Older servers leave it out.
    public var followersSee: Bool?

    public var isImported: Bool { source.map { $0 != "manual" } ?? false }
}

/// Older workouts, newest first, and where to continue (nil: that was all).
public struct LogPage: Decodable, Equatable, Sendable {
    public var logs: [WorkoutLog]
    public var nextCursor: UUID?

    public init(logs: [WorkoutLog], nextCursor: UUID? = nil) {
        self.logs = logs
        self.nextCursor = nextCursor
    }
}

public struct Today: Codable, Equatable, Sendable {
    public var date: LocalDay
    public var plan: TodayPlan?
    public var week: TodayWeek?
    public var sessions: [PlannedSession]
    public var nextSession: PlannedSession?
    public var logs: [WorkoutLog]
    /// From the coach, once there is health data. Missing on older servers.
    public var readiness: Readiness?
    /// The newest pending coach suggestion.
    public var suggestion: Suggestion?

    public func log(for session: PlannedSession) -> WorkoutLog? {
        logs.first { $0.sessionId == session.id }
    }
}

// MARK: - Requests

public struct CreatePlanRequest: Encodable, Equatable, Sendable {
    public struct GoalInput: Encodable, Equatable, Sendable {
        public var type: String
        public var targetSeconds: Int?
        public var raceDate: LocalDay?
        public var format: String
        public var division: String
        public var weightClass: String
    }

    public struct Benchmarks: Encodable, Equatable, Sendable {
        public var oneKmS: Int?
        public var fiveKmS: Int?
        /// Station number ("1" to "8") to seconds.
        public var stationsS: [String: Int]?

        public init(oneKmS: Int? = nil, fiveKmS: Int? = nil, stationsS: [String: Int]? = nil) {
            self.oneKmS = oneKmS
            self.fiveKmS = fiveKmS
            self.stationsS = stationsS
        }
    }

    public struct PastSplits: Encodable, Equatable, Sendable {
        public var runs: [Int]
        public var stations: [Int]
        public var roxzone: Int
    }

    /// Injuries and limits. Needs the health_data consent.
    public struct Constraints: Encodable, Equatable, Sendable {
        public var avoidBodyAreas: [String]?
        public var intensityCap: Int?
    }

    /// About the athlete, for the coach. Health data: only sent when the
    /// person allows their health info, under the health_data consent.
    public struct Athlete: Encodable, Equatable, Sendable {
        /// "first_race", "some_races" or "many_races".
        public var experience: String
        public var age: Int?
        public var heightCm: Int?
        public var weightKg: Int?
        /// "men" or "women", from the race category.
        public var sex: String?
    }

    public var name: String?
    public var tier: String
    public var startDate: LocalDay?
    public var daysPerWeek: Int?
    public var maxSessionMinutes: Int?
    public var goal: GoalInput
    public var benchmarks: Benchmarks?
    public var pastSplits: PastSplits?
    public var constraints: Constraints?
    public var athlete: Athlete? = nil
}

/// One step of a workout as it was done: a rep, a set, a run, a station or
/// the changeover between them.
public struct BlockResult: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case work, changeover }

    public var blockId: UUID?
    public var exerciseId: String?
    public var kind: Kind
    /// Order in the workout, from 0.
    public var position: Int
    /// The rep, set or round, from 1.
    public var round: Int?
    public var reps: Int?
    public var distanceM: Int?
    public var durationS: Int?
    public var loadKg: Double?
    public var paceSKm: Int?

    public init(blockId: UUID? = nil, exerciseId: String? = nil, kind: Kind = .work, position: Int, round: Int? = nil,
                reps: Int? = nil, distanceM: Int? = nil, durationS: Int? = nil, loadKg: Double? = nil, paceSKm: Int? = nil) {
        self.blockId = blockId
        self.exerciseId = exerciseId
        self.kind = kind
        self.position = position
        self.round = round
        self.reps = reps
        self.distanceM = distanceM
        self.durationS = durationS
        self.loadKg = loadKg
        self.paceSKm = paceSKm
    }
}

public struct CreateLogRequest: Codable, Equatable, Sendable {
    public var sessionId: UUID?
    public var completedAt: Date
    public var kind: String?
    public var status: LogStatus
    public var durationMinutes: Int?
    public var rpe: Int?
    public var painFlag: Bool
    public var notes: String?
    /// Watch workouts: these feed the coach's endurance trend.
    public var avgHr: Int?
    public var distanceM: Int?
    /// "healthkit" for workouts read from Apple Health.
    public var source: String?
    /// The time of each step, from the workout timer.
    public var blockResults: [BlockResult]?

    public init(sessionId: UUID?, completedAt: Date = .now, kind: String? = nil, status: LogStatus,
                durationMinutes: Int?, rpe: Int?, painFlag: Bool = false, notes: String? = nil,
                avgHr: Int? = nil, distanceM: Int? = nil, source: String? = nil,
                blockResults: [BlockResult]? = nil) {
        self.blockResults = blockResults.flatMap { $0.isEmpty ? nil : $0 }
        self.avgHr = avgHr.flatMap { (30...230).contains($0) ? $0 : nil }
        self.distanceM = distanceM.flatMap { $0 >= 0 ? $0 : nil }
        self.source = source
        self.sessionId = sessionId
        self.completedAt = completedAt
        self.kind = kind
        self.status = status
        self.durationMinutes = status == .skipped ? nil : durationMinutes
        self.rpe = status == .skipped ? nil : rpe
        self.painFlag = painFlag
        self.notes = notes.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    /// The same workout without its planned session, for when that session
    /// no longer exists (the plan was rebuilt or deleted).
    public func withoutSession() -> CreateLogRequest {
        var copy = self
        copy.sessionId = nil
        return copy
    }
}

public struct SessionPatch: Encodable, Equatable, Sendable {
    public var status: SessionStatus?
    public var scheduledOn: LocalDay?
    /// Only with status skipped.
    public var skipReason: String?

    public init(status: SessionStatus? = nil, scheduledOn: LocalDay? = nil, skipReason: String? = nil) {
        self.status = status
        self.scheduledOn = scheduledOn
        self.skipReason = status == .skipped ? skipReason : nil
    }
}

// MARK: - Formatting

public enum Pace {
    /// 275 -> "4:35"
    public static func format(_ secondsPerKm: Int) -> String {
        String(format: "%d:%02d", secondsPerKm / 60, secondsPerKm % 60)
    }
}

/// The eight Hyrox stations in race order.
public enum Stations {
    public static let names = ["SkiErg", "Sled push", "Sled pull", "Burpee broad jumps",
                               "Rowing", "Farmers carry", "Sandbag lunges", "Wall balls"]
}
