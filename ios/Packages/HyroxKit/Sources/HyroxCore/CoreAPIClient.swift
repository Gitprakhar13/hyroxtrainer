import Foundation

public enum CoreAPIError: Error, Equatable, Sendable {
    /// No Core API URL in the build settings.
    case notConfigured
    /// No signed-in (or guest) session yet.
    case signedOut
    case offline
    /// The API answered with an error body.
    case server(status: Int, code: String, message: String)
    case decoding(String)

    public var message: String {
        switch self {
        case .notConfigured: "The plan service isn't set up in this build yet (CORE_API_URL)."
        case .signedOut: "Sign in or continue as a guest first."
        case .offline: "You're offline. Try again when you're connected."
        case .server(_, _, let message): message
        case .decoding: "The app and the server disagree. Update the app and try again."
        }
    }
}

/// The calls the app makes to the Core API (api/openapi.yaml). The live
/// client in the app, a fake in tests and previews.
public extension CoreAPI {
    func grantConsent(_ scope: String, policyVersion: String) async throws {}
    func revokeConsent(_ scope: String) async throws {}
    func activeConsents() async throws -> [Consent] { throw CoreAPIError.notConfigured }
    func leaveGuest() async throws {}
    func revokeApple(authorizationCode: String) async throws {}
    // The coach routes. Fakes that don't care get "not set up".
    func uploadDailyMetrics(_ days: [DailyMetrics]) async throws -> DailyMetricsStored { throw CoreAPIError.notConfigured }
    func suggestions() async throws -> [Suggestion] { [] }
    func accept(suggestion id: UUID, idempotencyKey: String) async throws -> SuggestionAccepted { throw CoreAPIError.notConfigured }
    func decline(suggestion id: UUID, reason: String?) async throws -> Suggestion { throw CoreAPIError.notConfigured }
    func ease(session id: UUID) async throws -> SuggestionAccepted { throw CoreAPIError.notConfigured }
    /// A new 5 km time for a plan; the engine recomputes the prediction.
    func setFiveK(plan id: UUID, seconds: Int) async throws -> JobQueued { throw CoreAPIError.notConfigured }
    func logs(after cursor: UUID) async throws -> LogPage { LogPage(logs: []) }
    func deleteLog(_ id: UUID) async throws { throw CoreAPIError.notConfigured }
    func exportData() async throws -> Data { throw CoreAPIError.notConfigured }
    func shareLog(_ id: UUID, on: Bool) async throws -> WorkoutLog { throw CoreAPIError.notConfigured }
    // Coach notifications.
    func registerPushToken(_ token: String, environment: String, timeZone: String) async throws {}
    func unregisterPushToken(_ token: String) async throws {}
}

public protocol CoreAPI: Sendable {
    func me() async throws -> Me
    func createPlan(_ request: CreatePlanRequest, idempotencyKey: String) async throws -> CreatePlanResponse
    /// Grants a consent (health_data, ai_processing, friend_sharing). Safe to repeat.
    func grantConsent(_ scope: String, policyVersion: String) async throws
    func revokeConsent(_ scope: String) async throws
    /// What the person has agreed to and not taken back.
    func activeConsents() async throws -> [Consent]
    /// This guest is switching to an existing account: the server deletes
    /// the guest in 30 days unless it is used again.
    func leaveGuest() async throws
    /// Ends the app's Sign in with Apple connection, before Delete Account.
    func revokeApple(authorizationCode: String) async throws
    func uploadDailyMetrics(_ days: [DailyMetrics]) async throws -> DailyMetricsStored
    func suggestions() async throws -> [Suggestion]
    func accept(suggestion id: UUID, idempotencyKey: String) async throws -> SuggestionAccepted
    func decline(suggestion id: UUID, reason: String?) async throws -> Suggestion
    /// Makes today's session shorter and easier. Says nothing about why.
    func ease(session id: UUID) async throws -> SuggestionAccepted
    /// Coach notifications: this phone's APNs token (hex), "sandbox" or
    /// "production", and its time zone for quiet hours.
    func registerPushToken(_ token: String, environment: String, timeZone: String) async throws
    func unregisterPushToken(_ token: String) async throws
    func job(_ id: UUID) async throws -> JobStatus
    func plans() async throws -> [PlanSummary]
    func plan(_ id: UUID) async throws -> PlanTree
    func accept(plan id: UUID) async throws -> PlanTree
    func activate(plan id: UUID) async throws -> PlanTree
    func archive(plan id: UUID) async throws -> PlanTree
    func setFiveK(plan id: UUID, seconds: Int) async throws -> JobQueued
    /// Deletes a plan that is not the active one. Logged workouts are kept.
    func delete(plan id: UUID) async throws
    func update(session id: UUID, _ patch: SessionPatch) async throws -> PlannedSession
    func today(_ day: LocalDay) async throws -> Today
    func log(_ request: CreateLogRequest, idempotencyKey: String) async throws -> WorkoutLog
    /// Every log in the range, newest first.
    func logs(from: LocalDay, to: LocalDay) async throws -> [WorkoutLog]
    /// The logs older than this one, a page at a time.
    func logs(after cursor: UUID) async throws -> LogPage
    /// Deletes a workout for good.
    func deleteLog(_ id: UUID) async throws
    /// Everything stored about the person, as a JSON file.
    func exportData() async throws -> Data
    /// Shows one workout to followers, or hides it from them.
    func shareLog(_ id: UUID, on: Bool) async throws -> WorkoutLog
    // Account (profile edit, photo, delete).
    func updateProfile(_ patch: ProfilePatch) async throws -> Me
    /// The account photo, or nil when there is none.
    func photo() async throws -> Data?
    func uploadPhoto(_ jpeg: Data) async throws
    func deletePhoto() async throws
    /// Deletes the account and all of its data on the server, now.
    func deleteAccount() async throws
    // Social (HyroxCore/Social.swift).
    func searchPeople(_ query: String) async throws -> [Person]
    func person(_ id: UUID) async throws -> PersonProfile
    /// Their photo, or nil when there is none.
    func personPhoto(_ id: UUID) async throws -> Data?
    func follow(_ id: UUID) async throws -> Person
    /// Unfollow, or take back a request.
    func unfollow(_ id: UUID) async throws
    func followRequests() async throws -> [Person]
    func answerFollowRequest(_ id: UUID, accept: Bool) async throws
    func followers() async throws -> [Person]
    func following() async throws -> [Person]
    /// People you follow who follow you back.
    func partners() async throws -> [Person]
    func removeFollower(_ id: UUID) async throws
    func block(_ id: UUID) async throws
    func unblock(_ id: UUID) async throws
    func blocked() async throws -> [Person]
    func report(_ id: UUID, reason: ReportReason, details: String?) async throws
    func feed(before: Date?) async throws -> FeedPage
    /// React to someone's workout with an emoji, or take yours back (nil).
    func react(_ logID: UUID, with reaction: Reaction?) async throws -> ReactionState
    /// Mute (on) or unmute the pushes about someone's finished workouts.
    func mute(_ id: UUID, on: Bool) async throws -> Person
    func trainInvites() async throws -> [TrainInvite]
    func sendTrainInvite(_ invite: NewTrainInvite) async throws -> TrainInvite
    func answer(invite id: UUID, _ answer: InviteAnswer) async throws -> TrainInvite
}

/// Defaults so test fakes only implement what they use.
public extension CoreAPI {
    func updateProfile(_ patch: ProfilePatch) async throws -> Me { throw CoreAPIError.notConfigured }
    func photo() async throws -> Data? { nil }
    func uploadPhoto(_ jpeg: Data) async throws { throw CoreAPIError.notConfigured }
    func deletePhoto() async throws { throw CoreAPIError.notConfigured }
    func deleteAccount() async throws { throw CoreAPIError.notConfigured }
    func delete(plan id: UUID) async throws { throw CoreAPIError.notConfigured }
}

/// URLSession client. `token` returns the current Supabase access token.
public final class CoreAPIClient: CoreAPI, @unchecked Sendable {
    public typealias TokenProvider = @Sendable () async -> String?

    private let baseURL: URL
    private let session: URLSession
    private let token: TokenProvider

    public init(baseURL: URL, session: URLSession = .shared, token: @escaping TokenProvider) {
        self.baseURL = baseURL
        self.session = session
        self.token = token
    }

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            if let date = CoreAPIClient.isoFractional.date(from: raw) ?? CoreAPIClient.iso.date(from: raw) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(raw)"))
        }
        return d
    }()

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(CoreAPIClient.iso.string(from: date))
        }
        return e
    }()

    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    nonisolated(unsafe) private static let iso = ISO8601DateFormatter()

    // MARK: - Endpoints

    public func me() async throws -> Me { try await send("GET", "/v1/me") }

    public func createPlan(_ request: CreatePlanRequest, idempotencyKey: String) async throws -> CreatePlanResponse {
        try await send("POST", "/v1/plans", body: request, idempotencyKey: idempotencyKey)
    }

    public func grantConsent(_ scope: String, policyVersion: String) async throws {
        struct Grant: Encodable { var scope: String; var policyVersion: String }
        struct Granted: Decodable { var scope: String }
        let _: Granted = try await send("POST", "/v1/me/consents", body: Grant(scope: scope, policyVersion: policyVersion))
    }

    public func revokeConsent(_ scope: String) async throws {
        struct Revoked: Decodable {}
        let _: Revoked = try await send("DELETE", "/v1/me/consents/\(scope)")
    }

    public func activeConsents() async throws -> [Consent] {
        struct List: Decodable { var consents: [Consent] }
        let list: List = try await send("GET", "/v1/me/consents")
        return list.consents
    }

    public func leaveGuest() async throws {
        let _: Nothing = try await send("POST", "/v1/me/leave-guest")
    }

    public func revokeApple(authorizationCode: String) async throws {
        struct Body: Encodable { var authorizationCode: String }
        let _: Nothing = try await send("POST", "/v1/me/revoke-apple", body: Body(authorizationCode: authorizationCode))
    }

    public func uploadDailyMetrics(_ days: [DailyMetrics]) async throws -> DailyMetricsStored {
        try await send("PUT", "/v1/me/daily-metrics", body: DailyMetricsUpload(days: days))
    }

    public func suggestions() async throws -> [Suggestion] {
        let list: SuggestionList = try await send("GET", "/v1/suggestions", query: [URLQueryItem(name: "status", value: "pending")])
        return list.suggestions
    }

    public func accept(suggestion id: UUID, idempotencyKey: String) async throws -> SuggestionAccepted {
        try await send("POST", "/v1/suggestions/\(id.apiString)/accept", body: Empty(), idempotencyKey: idempotencyKey)
    }

    public func ease(session id: UUID) async throws -> SuggestionAccepted {
        try await send("POST", "/v1/sessions/\(id.apiString)/ease", body: Empty())
    }

    public func decline(suggestion id: UUID, reason: String?) async throws -> Suggestion {
        struct Body: Encodable { var reason: String? }
        let declined: SuggestionDeclined = try await send("POST", "/v1/suggestions/\(id.apiString)/decline", body: Body(reason: reason))
        return declined.suggestion
    }

    public func registerPushToken(_ token: String, environment: String, timeZone: String) async throws {
        struct Body: Encodable { var token: String; var environment: String; var timezone: String }
        _ = try await raw("PUT", "/v1/me/push-token", body: Body(token: token, environment: environment, timezone: timeZone))
    }

    public func unregisterPushToken(_ token: String) async throws {
        _ = try await raw("DELETE", "/v1/me/push-token/\(token)")
    }

    public func job(_ id: UUID) async throws -> JobStatus { try await send("GET", "/v1/jobs/\(id.apiString)") }

    public func plans() async throws -> [PlanSummary] {
        struct List: Decodable { var plans: [PlanSummary] }
        let list: List = try await send("GET", "/v1/plans")
        return list.plans
    }

    public func plan(_ id: UUID) async throws -> PlanTree { try await send("GET", "/v1/plans/\(id.apiString)") }

    public func accept(plan id: UUID) async throws -> PlanTree {
        try await send("POST", "/v1/plans/\(id.apiString)/accept")
    }

    public func activate(plan id: UUID) async throws -> PlanTree {
        try await send("POST", "/v1/plans/\(id.apiString)/activate")
    }

    public func archive(plan id: UUID) async throws -> PlanTree {
        try await send("POST", "/v1/plans/\(id.apiString)/archive")
    }

    public func setFiveK(plan id: UUID, seconds: Int) async throws -> JobQueued {
        struct Body: Encodable { var fiveKmS: Int }
        return try await send("POST", "/v1/plans/\(id.apiString)/benchmarks", body: Body(fiveKmS: seconds))
    }

    public func delete(plan id: UUID) async throws {
        struct Deleted: Decodable {}
        let _: Deleted = try await send("DELETE", "/v1/plans/\(id.apiString)")
    }

    public func update(session id: UUID, _ patch: SessionPatch) async throws -> PlannedSession {
        try await send("PATCH", "/v1/sessions/\(id.apiString)", body: patch)
    }

    public func today(_ day: LocalDay) async throws -> Today {
        try await send("GET", "/v1/today", query: [URLQueryItem(name: "date", value: day.iso)])
    }

    public func log(_ request: CreateLogRequest, idempotencyKey: String) async throws -> WorkoutLog {
        try await send("POST", "/v1/logs", body: request, idempotencyKey: idempotencyKey)
    }

    public func logs(from: LocalDay, to: LocalDay) async throws -> [WorkoutLog] {
        let range = [URLQueryItem(name: "from", value: from.iso), URLQueryItem(name: "to", value: to.iso)]
        var page: LogPage = try await send("GET", "/v1/logs", query: range)
        var all = page.logs
        // The server answers 200 at a time.
        while let cursor = page.nextCursor {
            page = try await send("GET", "/v1/logs", query: range + [URLQueryItem(name: "cursor", value: cursor.apiString)])
            all += page.logs
        }
        return all
    }

    public func logs(after cursor: UUID) async throws -> LogPage {
        try await send("GET", "/v1/logs", query: [URLQueryItem(name: "cursor", value: cursor.apiString)])
    }

    public func updateProfile(_ patch: ProfilePatch) async throws -> Me {
        try await send("PATCH", "/v1/me", body: patch)
    }

    public func photo() async throws -> Data? {
        do {
            return try await raw("GET", "/v1/me/photo")
        } catch CoreAPIError.server(status: 404, _, _) {
            return nil
        }
    }

    public func uploadPhoto(_ jpeg: Data) async throws {
        struct Upload: Encodable { var contentType: String; var data: String }
        struct Saved: Decodable {}
        let _: Saved = try await send("PUT", "/v1/me/photo", body: Upload(contentType: "image/jpeg", data: jpeg.base64EncodedString()))
    }

    public func exportData() async throws -> Data { try await raw("GET", "/v1/me/export") }

    public func deleteLog(_ id: UUID) async throws {
        let _: Nothing = try await send("DELETE", "/v1/logs/\(id.apiString)")
    }

    public func shareLog(_ id: UUID, on: Bool) async throws -> WorkoutLog {
        struct Body: Encodable { var shareWithFollowers: Bool }
        return try await send("PATCH", "/v1/logs/\(id.apiString)", body: Body(shareWithFollowers: on))
    }

    public func deletePhoto() async throws {
        struct Removed: Decodable {}
        let _: Removed = try await send("DELETE", "/v1/me/photo")
    }

    public func deleteAccount() async throws {
        struct Deleted: Decodable {}
        let _: Deleted = try await send("DELETE", "/v1/me")
    }

    // MARK: - Social

    private struct People: Decodable { var people: [Person] }
    private struct Nothing: Decodable {}

    public func searchPeople(_ query: String) async throws -> [Person] {
        let list: People = try await send("GET", "/v1/users/search", query: [URLQueryItem(name: "q", value: query)])
        return list.people
    }

    public func person(_ id: UUID) async throws -> PersonProfile { try await send("GET", "/v1/users/\(id.apiString)") }

    public func personPhoto(_ id: UUID) async throws -> Data? {
        do {
            return try await raw("GET", "/v1/users/\(id.apiString)/photo")
        } catch CoreAPIError.server(status: 404, _, _) {
            return nil
        }
    }

    public func follow(_ id: UUID) async throws -> Person { try await send("POST", "/v1/users/\(id.apiString)/follow") }

    public func unfollow(_ id: UUID) async throws {
        let _: Nothing = try await send("DELETE", "/v1/users/\(id.apiString)/follow")
    }

    public func followRequests() async throws -> [Person] {
        let list: People = try await send("GET", "/v1/me/follow-requests")
        return list.people
    }

    public func answerFollowRequest(_ id: UUID, accept: Bool) async throws {
        _ = try await raw("POST", "/v1/me/follow-requests/\(id.apiString)/\(accept ? "accept" : "decline")")
    }

    public func followers() async throws -> [Person] {
        let list: People = try await send("GET", "/v1/me/followers")
        return list.people
    }

    public func following() async throws -> [Person] {
        let list: People = try await send("GET", "/v1/me/following")
        return list.people
    }

    public func partners() async throws -> [Person] {
        let list: People = try await send("GET", "/v1/me/partners")
        return list.people
    }

    public func removeFollower(_ id: UUID) async throws {
        let _: Nothing = try await send("DELETE", "/v1/me/followers/\(id.apiString)")
    }

    public func block(_ id: UUID) async throws {
        _ = try await raw("POST", "/v1/users/\(id.apiString)/block")
    }

    public func unblock(_ id: UUID) async throws {
        let _: Nothing = try await send("DELETE", "/v1/users/\(id.apiString)/block")
    }

    public func blocked() async throws -> [Person] {
        let list: People = try await send("GET", "/v1/me/blocks")
        return list.people
    }

    public func report(_ id: UUID, reason: ReportReason, details: String?) async throws {
        struct Body: Encodable { var reason: ReportReason; var details: String? }
        _ = try await raw("POST", "/v1/users/\(id.apiString)/report", body: Body(reason: reason, details: details))
    }

    public func feed(before: Date?) async throws -> FeedPage {
        var query = [URLQueryItem(name: "limit", value: "20")]
        if let before { query.append(URLQueryItem(name: "before", value: Self.isoFractional.string(from: before))) }
        return try await send("GET", "/v1/feed", query: query)
    }

    public func react(_ logID: UUID, with reaction: Reaction?) async throws -> ReactionState {
        struct Body: Encodable { var emoji: Reaction }
        let path = "/v1/workouts/\(logID.apiString)/reaction"
        if let reaction { return try await send("PUT", path, body: Body(emoji: reaction)) }
        return try await send("DELETE", path)
    }

    public func mute(_ id: UUID, on: Bool) async throws -> Person {
        try await send(on ? "PUT" : "DELETE", "/v1/users/\(id.apiString)/mute")
    }

    public func trainInvites() async throws -> [TrainInvite] {
        struct List: Decodable { var invites: [TrainInvite] }
        let list: List = try await send("GET", "/v1/train-invites")
        return list.invites
    }

    public func sendTrainInvite(_ invite: NewTrainInvite) async throws -> TrainInvite {
        try await send("POST", "/v1/train-invites", body: invite)
    }

    public func answer(invite id: UUID, _ answer: InviteAnswer) async throws -> TrainInvite {
        try await send("POST", "/v1/train-invites/\(id.apiString)/\(answer.rawValue)")
    }

    // MARK: - Transport

    private struct Empty: Encodable {}
    private struct ErrorBody: Decodable {
        struct Inner: Decodable { var code: String; var message: String }
        var error: Inner
    }

    private func send<Response: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [],
                                           idempotencyKey: String? = nil) async throws -> Response {
        try await send(method, path, query: query, body: Optional<Empty>.none, idempotencyKey: idempotencyKey)
    }

    private func send<Body: Encodable, Response: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [],
                                                            body: Body?, idempotencyKey: String? = nil) async throws -> Response {
        let data = try await raw(method, path, query: query, body: body, idempotencyKey: idempotencyKey)
        do {
            // 204 No Content (consent revoked) decodes as an empty object.
            return try Self.decoder.decode(Response.self, from: data.isEmpty ? Data("{}".utf8) : data)
        } catch {
            throw CoreAPIError.decoding(String(describing: error))
        }
    }

    private func raw(_ method: String, _ path: String, query: [URLQueryItem] = []) async throws -> Data {
        try await raw(method, path, query: query, body: Optional<Empty>.none)
    }

    /// The response body of a 2xx answer; anything else throws.
    private func raw<Body: Encodable>(_ method: String, _ path: String, query: [URLQueryItem] = [],
                                      body: Body?, idempotencyKey: String? = nil) async throws -> Data {
        guard let token = await token() else { throw CoreAPIError.signedOut }
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw CoreAPIError.notConfigured }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let idempotencyKey { request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.encoder.encode(body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost:
                throw CoreAPIError.offline
            default:
                throw CoreAPIError.server(status: 0, code: "network", message: error.localizedDescription)
            }
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if let body = try? Self.decoder.decode(ErrorBody.self, from: data) {
                throw CoreAPIError.server(status: status, code: body.error.code, message: body.error.message)
            }
            throw CoreAPIError.server(status: status, code: "http_\(status)", message: "The server returned \(status).")
        }
        return data
    }
}

extension UUID {
    /// Lowercase, as Postgres prints it.
    var apiString: String { uuidString.lowercased() }
}
