import AuthKit
import Foundation
import HyroxCore
import Observation
import WorkoutActivity
import WorkoutCore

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
    public let health: HealthModel
    public let coach: CoachModel
    /// Whether Google's AI may write and review the plan.
    public let ai: AIConsentModel
    public let notifications: NotificationModel
    public let profile: ProfileModel
    public let social: SocialModel
    public let reminders: ReminderModel
    /// The Watch app: today's plan out, finished workouts in.
    public let watch: WatchBridge
    public var tab: AppTab = .today
    /// Sign Up or Sign In, when showing.
    public var accountSheet: AccountSheetMode?
    /// Sign Up was started to build a plan: open the questions once signed in.
    public var intakeAfterSignUp = false
    /// The three quick steps that build the person's own plan.
    public var showIntake = false
    /// The workout on screen, for the lock screen's Pause and Next.
    var activeWorkout: WorkoutRun?

    public init(config: AppConfig?, configProblem: String?, store: LocalStore, backend: any AuthBackend,
                api: (any CoreAPI)? = nil, planCache: PlanCache = PlanCache(), sample: SamplePlan = .racer(),
                health: HealthModel? = nil, notifications: NotificationModel? = nil,
                reminderScheduler: (any ReminderScheduler)? = nil, reminderDefaults: UserDefaults = .standard,
                watchTransport: (any WatchTransport)? = nil) {
        self.config = config
        self.configProblem = configProblem
        self.store = store
        self.sample = sample
        let plans = PlanStore(api: api, cache: planCache)
        self.plans = plans
        let healthModel = health ?? HealthModel(source: nil, cache: planCache)
        self.health = healthModel
        let notificationModel = notifications ?? NotificationModel(api: api, permission: nil)
        self.notifications = notificationModel
        let coach = CoachModel(api: api, health: healthModel, plans: plans, notifications: notificationModel)
        self.coach = coach
        let ai = AIConsentModel(api: api)
        self.ai = ai
        let profile = ProfileModel(api: api)
        self.profile = profile
        let social = SocialModel(api: api)
        self.social = social
        let reminders = ReminderModel(plans: plans, scheduler: reminderScheduler, defaults: reminderDefaults)
        self.reminders = reminders
        let watch = WatchBridge(plans: plans, transport: watchTransport, defaults: reminderDefaults)
        self.watch = watch
        self.auth = AuthModel(backend: backend, onChange: { user in
            coach.accountChanged(to: user?.id)
            watch.accountChanged(to: user?.id)
            ai.accountChanged(to: user?.id)
            if let user {
                store.saveAccount(userID: user.id, isGuest: user.isGuest, email: user.email)
                Task {
                    await plans.refresh()
                    await watch.logReceived()
                    await profile.load()
                    await notificationModel.refresh()
                }
            } else {
                store.clearAccount()
                plans.reset()
                profile.reset()
                social.reset()
                Task { await reminders.clear() }
            }
        }, leaveGuest: {
            _ = try? await api?.leaveGuest()
        })
        WorkoutCommandCenter.handler = { [weak self] command in
            self?.handleWorkout(command)
        }
    }

    /// A lock screen button. With no workout open (the app was closed since),
    /// the stale Live Activity is cleared instead.
    func handleWorkout(_ command: WorkoutCommand) {
        if let activeWorkout {
            activeWorkout.handle(command)
        } else {
            #if canImport(ActivityKit) && os(iOS)
            LiveWorkoutActivity.endAll()
            #endif
        }
    }

    /// Sign Up or "Make It Mine": sign up with Apple or Google first, then
    /// the plan questions, so the plan belongs to the account from the start.
    public func startOwnPlan() {
        if case .signedIn = auth.state {
            showIntake = true
        } else {
            intakeAfterSignUp = true
            accountSheet = .signUp
        }
    }

    /// The "Your plan is ready" notification was tapped: open the plan. The
    /// app may have been closed since, or the plan started already.
    public func openBuiltPlan() {
        tab = .plan
        plans.resumeBuild()
        if plans.isBuildUnderWay { showIntake = true }
    }

    /// The account sheet closed: carry on to the questions if that was the point.
    public func accountSheetClosed() {
        guard intakeAfterSignUp else { return }
        intakeAfterSignUp = false
        if case .signedIn = auth.state, plans.activePlan == nil { showIntake = true }
    }

    /// Asks for Apple Health, then reads it at once, so recovery shows
    /// without reopening the app.
    func connectHealth() async {
        await health.connect()
        if health.isConnected { await coach.refresh(force: true) }
    }

    /// Sign out: this phone stops getting the person's coach notifications
    /// first (the call needs the session). Signing out clears this phone, so
    /// workouts still waiting to sync are sent before. If some can't be,
    /// nothing happens and it returns false, unless `discardingUnsent`.
    @discardableResult
    public func signOut(discardingUnsent: Bool = false) async -> Bool {
        if !discardingUnsent {
            await watch.logReceived()
            await plans.flushPendingLogs()
            guard plans.pendingLogs.isEmpty else { return false }
        }
        // Turned coach sharing or AI off while offline: tell the server now.
        await coach.finishStopping()
        await ai.finishTurningOff()
        await notifications.signOut()
        await auth.signOut()
        return true
    }

    /// Delete Account: the server deletes everything, then the phone
    /// forgets the session and goes back to Welcome. Returns false (with
    /// profile.errorMessage set) when the server could not delete it.
    /// With a fresh code from Apple, the server first ends the app's Sign
    /// in with Apple connection.
    public func deleteAccount(appleCode: String? = nil) async -> Bool {
        guard await profile.deleteAccount(appleCode: appleCode) else { return false }
        watch.forgetReceived()
        await auth.accountDeleted()
        return true
    }

    public static func live() -> AppModel {
        let store = LocalStore()
        do {
            let config = try AppConfig.fromMainBundle()
            let backend = SupabaseAuthBackend(config: config)
            let api = config.coreAPIURL.map { url in
                CoreAPIClient(baseURL: url, token: { await backend.accessToken() })
            }
            #if canImport(ActivityKit) && os(iOS)
            // A workout left on the lock screen by an app that was closed.
            LiveWorkoutActivity.endAll()
            #endif
            return AppModel(config: config, configProblem: nil, store: store, backend: backend, api: api, health: .live(),
                            notifications: .live(api: api), reminderScheduler: ReminderModel.liveScheduler,
                            watchTransport: WatchBridge.liveTransport)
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
        AuthUser(id: user?.id ?? UUID(), isGuest: false, email: "you@example.com", providers: [credential.provider],
                 name: credential.fullName, avatarURL: credential.avatarURL)
    }
    func signIn(_ credential: IDTokenCredential) async throws -> AuthUser {
        AuthUser(id: UUID(), isGuest: false, email: "you@example.com", providers: [credential.provider],
                 name: credential.fullName, avatarURL: credential.avatarURL)
    }
    func signOut() async throws {}
}
