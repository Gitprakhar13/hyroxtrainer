import AuthKit
import Foundation
import HyroxCore
import Observation

/// Top-level app state: config, local store, auth and app-wide sheets.
@MainActor
@Observable
public final class AppModel {
    public let config: AppConfig?
    public let configProblem: String?
    public let store: LocalStore
    public let auth: AuthModel
    public let sample: SamplePlan
    public var showSignIn = false

    public init(config: AppConfig?, configProblem: String?, store: LocalStore, backend: any AuthBackend, sample: SamplePlan = .racer()) {
        self.config = config
        self.configProblem = configProblem
        self.store = store
        self.sample = sample
        self.auth = AuthModel(backend: backend) { user in
            if let user {
                store.saveAccount(userID: user.id, isGuest: user.isGuest, email: user.email)
            } else {
                store.clearAccount()
            }
        }
    }

    public static func live() -> AppModel {
        let store = LocalStore()
        do {
            let config = try AppConfig.fromMainBundle()
            return AppModel(config: config, configProblem: nil, store: store, backend: SupabaseAuthBackend(config: config))
        } catch {
            let problem = String(describing: error)
            return AppModel(config: nil, configProblem: problem, store: store, backend: UnconfiguredBackend(reason: problem))
        }
    }

    /// For SwiftUI previews and UI tests: no network, nothing saved.
    public static func preview(user: AuthUser? = nil) -> AppModel {
        let model = AppModel(
            config: nil,
            configProblem: nil,
            store: LocalStore(inMemory: true),
            backend: PreviewBackend(user: user)
        )
        return model
    }

    public func start() async {
        await auth.start()
    }
}

/// Backend for previews: starts as the given user, or creates a guest.
struct PreviewBackend: AuthBackend {
    var user: AuthUser?

    func restore() async -> AuthUser? { user }
    func signInAnonymously() async throws -> AuthUser { AuthUser(id: UUID(), isGuest: true) }
    func link(_ credential: IDTokenCredential) async throws -> AuthUser {
        AuthUser(id: user?.id ?? UUID(), isGuest: false, email: "you@example.com", providers: [credential.provider])
    }
    func signIn(_ credential: IDTokenCredential) async throws -> AuthUser {
        AuthUser(id: UUID(), isGuest: false, email: "you@example.com", providers: [credential.provider])
    }
    func signOut() async throws {}
}
