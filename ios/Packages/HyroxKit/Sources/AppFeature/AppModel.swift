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
    public let plans: PlanStore
    public var showSignIn = false
    /// The three quick steps that build the person's own plan.
    public var showIntake = false

    public init(config: AppConfig?, configProblem: String?, store: LocalStore, backend: any AuthBackend,
                api: (any CoreAPI)? = nil, planCache: PlanCache = PlanCache(), sample: SamplePlan = .racer()) {
        self.config = config
        self.configProblem = configProblem
        self.store = store
        self.sample = sample
        let plans = PlanStore(api: api, cache: planCache)
        self.plans = plans
        self.auth = AuthModel(backend: backend) { user in
            if let user {
                store.saveAccount(userID: user.id, isGuest: user.isGuest, email: user.email)
                Task { await plans.refresh() }
            } else {
                store.clearAccount()
                plans.reset()
            }
        }
    }

    /// "Make it mine": the intake needs an account (a guest is fine).
    public func startOwnPlan() {
        if auth.state.user == nil {
            Task {
                await auth.ensureGuest()
                if auth.state.user != nil { showIntake = true } else { showSignIn = true }
            }
        } else {
            showIntake = true
        }
    }

    public static func live() -> AppModel {
        let store = LocalStore()
        do {
            let config = try AppConfig.fromMainBundle()
            let backend = SupabaseAuthBackend(config: config)
            let api = config.coreAPIURL.map { url in
                CoreAPIClient(baseURL: url, token: { await backend.accessToken() })
            }
            return AppModel(config: config, configProblem: nil, store: store, backend: backend, api: api)
        } catch {
            let problem = String(describing: error)
            return AppModel(config: nil, configProblem: problem, store: store, backend: UnconfiguredBackend(reason: problem))
        }
    }

    /// For SwiftUI previews and UI tests: no network, nothing saved.
    public static func preview(user: AuthUser? = nil, api: (any CoreAPI)? = nil) -> AppModel {
        let model = AppModel(
            config: nil,
            configProblem: nil,
            store: LocalStore(inMemory: true),
            backend: PreviewBackend(user: user),
            api: api,
            planCache: .none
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
