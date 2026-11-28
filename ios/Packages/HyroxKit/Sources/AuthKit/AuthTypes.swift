import Foundation

/// The signed-in person as the app needs them. One id from first launch:
/// a guest who links Apple or Google keeps it.
public struct AuthUser: Equatable, Sendable {
    public var id: UUID
    public var isGuest: Bool
    public var email: String?
    public var providers: [IdentityProvider]
    /// From Apple (first sign-in only) or Google.
    public var name: String?
    /// Google's profile photo. Apple never shares one.
    public var avatarURL: URL?

    public init(id: UUID, isGuest: Bool, email: String? = nil, providers: [IdentityProvider] = [],
                name: String? = nil, avatarURL: URL? = nil) {
        self.id = id
        self.isGuest = isGuest
        self.email = email
        self.providers = providers
        self.name = name
        self.avatarURL = avatarURL
    }

    /// "Alex" from "Alex Lee".
    public var firstName: String? {
        name?.split(separator: " ").first.map(String.init)
    }

    /// Up to two letters for the avatar: from the name, else the email.
    public var initials: String {
        if let name, !name.isEmpty {
            let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
            return String(letters).uppercased()
        }
        if let local = email?.split(separator: "@").first, !local.isEmpty {
            return String(local.prefix(2)).uppercased()
        }
        return isGuest ? "G" : "A"
    }
}

public enum IdentityProvider: String, Sendable, Equatable, CaseIterable {
    case apple, google

    public var label: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        }
    }
}

/// An ID token from Apple or Google plus the raw nonce whose SHA-256 was
/// sent to the provider. Supabase checks the two match.
public struct IDTokenCredential: Equatable, Sendable {
    public var provider: IdentityProvider
    public var idToken: String
    public var rawNonce: String?
    public var accessToken: String?
    /// Apple only shares the name on the very first authorization.
    public var fullName: String?
    /// Google only.
    public var avatarURL: URL?

    public init(provider: IdentityProvider, idToken: String, rawNonce: String?, accessToken: String? = nil,
                fullName: String? = nil, avatarURL: URL? = nil) {
        self.provider = provider
        self.idToken = idToken
        self.rawNonce = rawNonce
        self.accessToken = accessToken
        self.fullName = fullName
        self.avatarURL = avatarURL
    }
}

public enum AuthFailure: Error, Equatable, Sendable {
    /// That Apple or Google account already belongs to another HyroxTrainer account.
    case identityAlreadyLinked
    case cancelled
    case notConfigured(String)
    case offline
    case other(String)

    public var message: String {
        switch self {
        case .identityAlreadyLinked: "That account is already in use."
        case .cancelled: "Sign-in was cancelled."
        case .notConfigured(let detail): detail
        case .offline: "You're offline. Try again when you're connected."
        case .other(let detail): detail
        }
    }
}

/// The calls the app makes to its auth provider. Supabase in the app, a
/// fake in tests.
public protocol AuthBackend: Sendable {
    /// The stored session's user, if any. Works offline.
    func restore() async -> AuthUser?
    func signInAnonymously() async throws -> AuthUser
    /// Adds the identity to the current (guest) user.
    func link(_ credential: IDTokenCredential) async throws -> AuthUser
    /// Signs in to the account that owns the identity, creating it if new.
    func signIn(_ credential: IDTokenCredential) async throws -> AuthUser
    func signOut() async throws
    /// A current access token for the Core API (refreshed if needed), or nil.
    func accessToken() async -> String?
}

public extension AuthBackend {
    func accessToken() async -> String? { nil }
}
