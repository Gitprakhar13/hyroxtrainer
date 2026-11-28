import Foundation
import HyroxCore
import Supabase

/// AuthBackend on Supabase Auth. Sessions are kept in the Keychain by the
/// Supabase SDK, so a reinstall on the same device usually restores a guest.
public final class SupabaseAuthBackend: AuthBackend, @unchecked Sendable {
    public let client: SupabaseClient

    public init(config: AppConfig) {
        client = SupabaseClient(
            supabaseURL: config.supabaseURL,
            supabaseKey: config.supabaseAnonKey,
            options: SupabaseClientOptions(auth: .init(emitLocalSessionAsInitialSession: true))
        )
    }

    public func restore() async -> AuthUser? {
        guard let stored = client.auth.currentSession else { return nil }
        // Refresh when online; keep the stored user when offline.
        if let fresh = try? await client.auth.session {
            return Self.map(fresh.user)
        }
        return Self.map(stored.user)
    }

    public func signInAnonymously() async throws -> AuthUser {
        try await run { try await self.client.auth.signInAnonymously().user }
    }

    public func link(_ credential: IDTokenCredential) async throws -> AuthUser {
        try await run { try await self.client.auth.linkIdentityWithIdToken(credentials: Self.oidc(credential)).user }
    }

    public func signIn(_ credential: IDTokenCredential) async throws -> AuthUser {
        try await run { try await self.client.auth.signInWithIdToken(credentials: Self.oidc(credential)).user }
    }

    public func signOut() async throws {
        // Local scope: signing out here leaves the person's other devices alone.
        try await client.auth.signOut(scope: .local)
    }

    public func accessToken() async -> String? {
        // `session` refreshes an expired access token with the refresh token.
        try? await client.auth.session.accessToken
    }

    // MARK: - Mapping

    static func oidc(_ credential: IDTokenCredential) -> OpenIDConnectCredentials {
        OpenIDConnectCredentials(
            provider: credential.provider == .apple ? .apple : .google,
            idToken: credential.idToken,
            accessToken: credential.accessToken,
            nonce: credential.rawNonce
        )
    }

    static func map(_ user: User) -> AuthUser {
        AuthUser(
            id: user.id,
            isGuest: user.isAnonymous,
            email: user.email.flatMap { $0.isEmpty ? nil : $0 },
            providers: (user.identities ?? []).compactMap { IdentityProvider(rawValue: $0.provider) }
        )
    }

    private func run(_ body: () async throws -> User) async throws -> AuthUser {
        do {
            return Self.map(try await body())
        } catch let error as AuthError {
            if error.errorCode == .identityAlreadyExists { throw AuthFailure.identityAlreadyLinked }
            throw AuthFailure.other(error.localizedDescription)
        } catch let error as URLError {
            if [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost].contains(error.code) {
                throw AuthFailure.offline
            }
            throw AuthFailure.other(error.localizedDescription)
        }
    }
}
