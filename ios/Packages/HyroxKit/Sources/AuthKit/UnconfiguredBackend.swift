/// Used when the build has no Supabase settings: the sample plan still
/// works, and sign-in explains what is missing.
public struct UnconfiguredBackend: AuthBackend {
    public let reason: String

    public init(reason: String) {
        self.reason = reason
    }

    public func restore() async -> AuthUser? { nil }
    public func signInAnonymously() async throws -> AuthUser { throw AuthFailure.notConfigured(reason) }
    public func link(_ credential: IDTokenCredential) async throws -> AuthUser { throw AuthFailure.notConfigured(reason) }
    public func signIn(_ credential: IDTokenCredential) async throws -> AuthUser { throw AuthFailure.notConfigured(reason) }
    public func signOut() async throws {}
}
