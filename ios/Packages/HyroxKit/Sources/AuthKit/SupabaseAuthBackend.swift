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
        let user = try await run { try await self.client.auth.linkIdentityWithIdToken(credentials: Self.oidc(credential)).user }
        return await saveProfile(from: credential, on: user)
    }

    public func signIn(_ credential: IDTokenCredential) async throws -> AuthUser {
        let user = try await run { try await self.client.auth.signInWithIdToken(credentials: Self.oidc(credential)).user }
        return await saveProfile(from: credential, on: user)
    }

    /// Apple shares the name only on the first sign-in, and linking a guest
    /// doesn't copy the provider's name or photo, so keep them in the
    /// account's metadata. Best effort: a failure keeps what we have.
    private func saveProfile(from credential: IDTokenCredential, on user: AuthUser) async -> AuthUser {
        var data: [String: AnyJSON] = [:]
        if user.name == nil, let name = credential.fullName, !name.isEmpty { data["full_name"] = .string(name) }
        if user.avatarURL == nil, let url = credential.avatarURL { data["avatar_url"] = .string(url.absoluteString) }
        guard !data.isEmpty else { return user }
        if let updated = try? await client.auth.update(user: UserAttributes(data: data)) {
            return Self.map(updated)
        }
        var user = user
        user.name = user.name ?? credential.fullName
        user.avatarURL = user.avatarURL ?? credential.avatarURL
        return user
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
            providers: (user.identities ?? []).compactMap { IdentityProvider(rawValue: $0.provider) },
            name: metadata(user, "full_name", "name"),
            avatarURL: metadata(user, "avatar_url", "picture").flatMap(URL.init(string:))
        )
    }

    private static func metadata(_ user: User, _ keys: String...) -> String? {
        for key in keys {
            if let value = user.userMetadata[key]?.stringValue, !value.isEmpty { return value }
        }
        return nil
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
