import Foundation

// Social (api/openapi.yaml, "Social"): find people, follow them, a feed of
// their finished workouts with kudos, and train-together invites. What the
// server sends about another person never includes heart rate, effort,
// pain flags, notes or health data.

/// Following state in one direction.
public enum FollowState: String, Codable, Sendable {
    case none, pending, accepted
}

/// Another person as you see them.
public struct Person: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var username: String?
    public var displayName: String?
    public var isPrivate: Bool
    public var photoUpdatedAt: Date?
    /// Seed of their drawn avatar (AvatarArt); older servers leave it out.
    public var avatarSeed: Int?
    /// You -> them.
    public var following: FollowState
    /// Them -> you.
    public var followsMe: FollowState

    public init(id: UUID, username: String? = nil, displayName: String? = nil, isPrivate: Bool = false,
                photoUpdatedAt: Date? = nil, avatarSeed: Int? = nil, following: FollowState = .none,
                followsMe: FollowState = .none) {
        self.avatarSeed = avatarSeed
        self.id = id
        self.username = username
        self.displayName = displayName
        self.isPrivate = isPrivate
        self.photoUpdatedAt = photoUpdatedAt
        self.following = following
        self.followsMe = followsMe
    }

    enum CodingKeys: String, CodingKey { case id, username, displayName, isPrivate, photoUpdatedAt, avatarSeed, following, followsMe }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        username = try c.decodeIfPresent(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        isPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        photoUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .photoUpdatedAt)
        avatarSeed = try c.decodeIfPresent(Int.self, forKey: .avatarSeed)
        following = try c.decodeIfPresent(FollowState.self, forKey: .following) ?? .none
        followsMe = try c.decodeIfPresent(FollowState.self, forKey: .followsMe) ?? .none
    }

    /// The name to show: their name, else @username.
    public var name: String {
        if let displayName, !displayName.isEmpty { return displayName }
        if let username { return "@\(username)" }
        return "Athlete"
    }

    /// "@sam_runs", when they have a tag.
    public var handle: String? { username.map { "@\($0)" } }

    public var initials: String {
        let words = (displayName ?? username ?? "?").split { $0 == " " || $0 == "_" }.prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }

    /// Their drawn avatar: the server's seed, else one from their id.
    public var avatarArt: AvatarArt { AvatarArt(seed: avatarSeed ?? AvatarArt.seed(for: id)) }

    /// You follow each other: you can train together.
    public var isPartner: Bool { following == .accepted && followsMe == .accepted }
}

/// Someone's profile page, limited by their privacy settings.
public struct PersonProfile: Codable, Equatable, Sendable {
    public struct Goal: Codable, Equatable, Sendable {
        public var type: String
        public var targetSeconds: Int?
        public var raceDate: LocalDay?
        public var format: String
        public var division: String
        public var planName: String?

        public init(type: String, targetSeconds: Int?, raceDate: LocalDay?, format: String, division: String, planName: String?) {
            self.type = type
            self.targetSeconds = targetSeconds
            self.raceDate = raceDate
            self.format = format
            self.division = division
            self.planName = planName
        }
    }

    public struct Week: Codable, Equatable, Sendable {
        public var planned: Int
        public var done: Int

        public init(planned: Int, done: Int) {
            self.planned = planned
            self.done = done
        }
    }

    public struct Visible: Codable, Equatable, Sendable {
        public var goal: Bool
        public var adherence: Bool
        public var workouts: Bool

        public init(goal: Bool, adherence: Bool, workouts: Bool) {
            self.goal = goal
            self.adherence = adherence
            self.workouts = workouts
        }
    }

    public var person: Person
    public var followersCount: Int
    public var followingCount: Int
    public var canTrainTogether: Bool
    public var goal: Goal?
    public var week: Week?
    public var workouts: [FeedItem]?
    public var visible: Visible

    enum CodingKeys: String, CodingKey { case followersCount, followingCount, canTrainTogether, goal, week, workouts, visible }

    public init(person: Person, followersCount: Int = 0, followingCount: Int = 0, canTrainTogether: Bool = false,
                goal: Goal? = nil, week: Week? = nil, workouts: [FeedItem]? = nil,
                visible: Visible = Visible(goal: false, adherence: false, workouts: false)) {
        self.person = person
        self.followersCount = followersCount
        self.followingCount = followingCount
        self.canTrainTogether = canTrainTogether
        self.goal = goal
        self.week = week
        self.workouts = workouts
        self.visible = visible
    }

    public init(from decoder: Decoder) throws {
        person = try Person(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        followersCount = try c.decodeIfPresent(Int.self, forKey: .followersCount) ?? 0
        followingCount = try c.decodeIfPresent(Int.self, forKey: .followingCount) ?? 0
        canTrainTogether = try c.decodeIfPresent(Bool.self, forKey: .canTrainTogether) ?? false
        goal = try c.decodeIfPresent(Goal.self, forKey: .goal)
        week = try c.decodeIfPresent(Week.self, forKey: .week)
        workouts = try c.decodeIfPresent([FeedItem].self, forKey: .workouts)
        visible = try c.decodeIfPresent(Visible.self, forKey: .visible) ?? Visible(goal: false, adherence: false, workouts: false)
    }

    public func encode(to encoder: Encoder) throws {
        try person.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(followersCount, forKey: .followersCount)
        try c.encode(followingCount, forKey: .followingCount)
        try c.encode(canTrainTogether, forKey: .canTrainTogether)
        try c.encodeIfPresent(goal, forKey: .goal)
        try c.encodeIfPresent(week, forKey: .week)
        try c.encodeIfPresent(workouts, forKey: .workouts)
        try c.encode(visible, forKey: .visible)
    }
}

/// A finished workout in the feed.
public struct FeedItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var user: Person
    public var completedAt: Date
    /// run, strength, stations, recovery or other.
    public var kind: String
    public var status: String
    public var durationMinutes: Int?
    public var distanceM: Int?
    public var sessionTitle: String?
    public var sessionType: String?
    public var kudosCount: Int
    public var kudosByMe: Bool

    public init(id: UUID, user: Person, completedAt: Date, kind: String, status: String = "completed",
                durationMinutes: Int? = nil, distanceM: Int? = nil, sessionTitle: String? = nil, sessionType: String? = nil,
                kudosCount: Int = 0, kudosByMe: Bool = false) {
        self.id = id
        self.user = user
        self.completedAt = completedAt
        self.kind = kind
        self.status = status
        self.durationMinutes = durationMinutes
        self.distanceM = distanceM
        self.sessionTitle = sessionTitle
        self.sessionType = sessionType
        self.kudosCount = kudosCount
        self.kudosByMe = kudosByMe
    }

    public var trainingKind: TrainingKind? { TrainingKind(rawValue: kind) }

    /// "Long run", else the kind: "Run", "Workout".
    public var title: String {
        if let sessionTitle, !sessionTitle.isEmpty { return sessionTitle }
        return trainingKind?.label ?? "Workout"
    }

    /// "35 min · 6.0 km" (or miles).
    public func detail(metric: Bool) -> String {
        var parts: [String] = []
        if let durationMinutes, durationMinutes > 0 { parts.append("\(durationMinutes) min") }
        if let distanceM, distanceM > 0 {
            parts.append(metric ? String(format: "%.1f km", Double(distanceM) / 1000)
                                : String(format: "%.1f mi", Double(distanceM) / 1609.344))
        }
        if status == "partial" { parts.append("partly done") }
        return parts.joined(separator: " · ")
    }
}

public struct FeedPage: Codable, Equatable, Sendable {
    public var items: [FeedItem]
    /// Pass as `before` for the next page; nil at the end.
    public var nextBefore: Date?

    public init(items: [FeedItem], nextBefore: Date? = nil) {
        self.items = items
        self.nextBefore = nextBefore
    }
}

public struct KudosState: Codable, Equatable, Sendable {
    public var kudosCount: Int
    public var kudosByMe: Bool

    public init(kudosCount: Int, kudosByMe: Bool) {
        self.kudosCount = kudosCount
        self.kudosByMe = kudosByMe
    }
}

/// A train-together invite you sent (host) or got (partner).
public struct TrainInvite: Codable, Identifiable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case pending, accepted, declined, cancelled }
    public enum Role: String, Codable, Sendable { case host, partner }

    public var id: UUID
    public var role: Role
    /// The other person.
    public var with: Person?
    public var title: String
    public var startsAt: Date
    public var place: String?
    public var note: String?
    public var status: Status
    public var sessionId: UUID?
    public var sessionType: String?
    public var sessionMinutes: Int?

    public init(id: UUID, role: Role, with: Person?, title: String, startsAt: Date, place: String? = nil, note: String? = nil,
                status: Status = .pending, sessionId: UUID? = nil, sessionType: String? = nil, sessionMinutes: Int? = nil) {
        self.id = id
        self.role = role
        self.with = with
        self.title = title
        self.startsAt = startsAt
        self.place = place
        self.note = note
        self.status = status
        self.sessionId = sessionId
        self.sessionType = sessionType
        self.sessionMinutes = sessionMinutes
    }

    /// The partner still has to answer.
    public var needsMyAnswer: Bool { role == .partner && status == .pending }
}

public struct NewTrainInvite: Encodable, Equatable, Sendable {
    public var partnerId: UUID
    public var startsAt: Date
    public var sessionId: UUID?
    public var title: String?
    public var place: String?
    public var note: String?

    public init(partnerId: UUID, startsAt: Date, sessionId: UUID? = nil, title: String? = nil, place: String? = nil, note: String? = nil) {
        self.partnerId = partnerId
        self.startsAt = startsAt
        self.sessionId = sessionId
        self.title = title
        self.place = place
        self.note = note
    }
}

public enum ReportReason: String, CaseIterable, Codable, Identifiable, Sendable {
    case spam, harassment, inappropriate, impersonation, other
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .spam: "Spam"
        case .harassment: "Harassment or bullying"
        case .inappropriate: "Inappropriate name or photo"
        case .impersonation: "Pretending to be someone"
        case .other: "Something else"
        }
    }
}

public enum InviteAnswer: String, Sendable { case accept, decline, cancel }

/// What followers see. "friends" means followers; "nobody" hides it.
public struct PrivacySettings: Codable, Equatable, Sendable {
    public var goal: String?
    public var predictedTime: String?
    public var adherence: String?
    public var workouts: String?

    public init(goal: String? = nil, predictedTime: String? = nil, adherence: String? = nil, workouts: String? = nil) {
        self.goal = goal
        self.predictedTime = predictedTime
        self.adherence = adherence
        self.workouts = workouts
    }

    public static func shows(_ value: String?) -> Bool { value != "nobody" }
    public static func value(_ shown: Bool) -> String { shown ? "friends" : "nobody" }
}

/// The social calls. Fakes that don't care get "not set up".
public extension CoreAPI {
    func searchPeople(_ query: String) async throws -> [Person] { throw CoreAPIError.notConfigured }
    func person(_ id: UUID) async throws -> PersonProfile { throw CoreAPIError.notConfigured }
    func personPhoto(_ id: UUID) async throws -> Data? { nil }
    func follow(_ id: UUID) async throws -> Person { throw CoreAPIError.notConfigured }
    func unfollow(_ id: UUID) async throws { throw CoreAPIError.notConfigured }
    func followRequests() async throws -> [Person] { [] }
    func answerFollowRequest(_ id: UUID, accept: Bool) async throws { throw CoreAPIError.notConfigured }
    func followers() async throws -> [Person] { [] }
    func following() async throws -> [Person] { [] }
    func partners() async throws -> [Person] { [] }
    func removeFollower(_ id: UUID) async throws { throw CoreAPIError.notConfigured }
    func block(_ id: UUID) async throws { throw CoreAPIError.notConfigured }
    func unblock(_ id: UUID) async throws { throw CoreAPIError.notConfigured }
    func blocked() async throws -> [Person] { [] }
    func report(_ id: UUID, reason: ReportReason, details: String?) async throws { throw CoreAPIError.notConfigured }
    func feed(before: Date?) async throws -> FeedPage { FeedPage(items: []) }
    func kudos(_ logID: UUID, on: Bool) async throws -> KudosState { throw CoreAPIError.notConfigured }
    func trainInvites() async throws -> [TrainInvite] { [] }
    func sendTrainInvite(_ invite: NewTrainInvite) async throws -> TrainInvite { throw CoreAPIError.notConfigured }
    func answer(invite id: UUID, _ answer: InviteAnswer) async throws -> TrainInvite { throw CoreAPIError.notConfigured }
}
