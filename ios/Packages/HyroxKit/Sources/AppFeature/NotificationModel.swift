import Foundation
import HyroxCore
import Observation
#if os(iOS)
import UIKit
import UserNotifications
#endif

/// The system side of notifications: Apple's permission prompt and the
/// registration for a push token. Live on a phone, a fake in tests.
public protocol PushPermission: Sendable {
    /// nil when the person hasn't been asked yet.
    func isAllowed() async -> Bool?
    /// Shows Apple's prompt; true when allowed.
    func request() async -> Bool
    /// Asks Apple for a token; it arrives in the app delegate.
    @MainActor func register()
}

/// Coach notifications (Prakhar 2026-11-28): the coach's suggested changes,
/// the weekly review, and "great work" notes after workouts and streaks. The
/// server sends them, with quiet hours (9 PM to 8 AM) and at most one
/// motivational note a day.
@MainActor
@Observable
public final class NotificationModel {
    public private(set) var isAllowed: Bool?
    private let api: (any CoreAPI)?
    private let permission: (any PushPermission)?
    private let defaults: UserDefaults
    private let environment: String
    private static let tokenKey = "pushToken"
    /// The server's "Your plan is ready" (engine notify.py).
    nonisolated static let planReadyKind = "plan_ready"

    public init(api: (any CoreAPI)?, permission: (any PushPermission)?, defaults: UserDefaults = .standard,
                environment: String = NotificationModel.defaultEnvironment) {
        self.api = api
        self.permission = permission
        self.defaults = defaults
        self.environment = environment
    }

    /// Debug builds from Xcode use Apple's sandbox; TestFlight and the App
    /// Store use production.
    public nonisolated static var defaultEnvironment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    /// The token this phone last registered, if any.
    public var token: String? { defaults.string(forKey: Self.tokenKey) }

    /// Right after the athlete turns on coach sharing, or while their first
    /// plan is being built: Apple's prompt, once.
    public func requestPermission() async {
        guard let permission, api != nil else { return }
        let allowed: Bool
        if let known = await permission.isAllowed() {
            allowed = known
        } else {
            allowed = await permission.request()
        }
        isAllowed = allowed
        if allowed { permission.register() }
    }

    /// On every launch while signed in: Apple can change the token, so
    /// register again when notifications are allowed. Never prompts.
    public func refresh() async {
        guard let permission, api != nil else { return }
        isAllowed = await permission.isAllowed()
        if isAllowed == true { permission.register() }
    }

    /// The token from the app delegate, sent to the server.
    public func didRegister(deviceToken: Data) async {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        await register(hex)
    }

    func register(_ hex: String, timeZone: TimeZone = .current) async {
        guard let api, !hex.isEmpty else { return }
        do {
            try await api.registerPushToken(hex, environment: environment, timeZone: timeZone.identifier)
            defaults.set(hex, forKey: Self.tokenKey)
        } catch {
            // Offline or signed out: the next launch registers again.
        }
    }

    /// Before signing out: this phone stops getting the person's coach
    /// messages. (Deleting the account removes the token on the server.)
    public func signOut() async {
        guard let token else { return }
        try? await api?.unregisterPushToken(token)
        defaults.removeObject(forKey: Self.tokenKey)
    }

    public static func live(api: (any CoreAPI)?) -> NotificationModel {
        #if os(iOS)
        NotificationModel(api: api, permission: SystemPushPermission())
        #else
        NotificationModel(api: api, permission: nil)
        #endif
    }
}

#if os(iOS)
struct SystemPushPermission: PushPermission {
    func isAllowed() async -> Bool? {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: nil
        case .authorized, .provisional, .ephemeral: true
        case .denied: false
        @unknown default: false
        }
    }

    func request() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    @MainActor func register() {
        UIApplication.shared.registerForRemoteNotifications()
    }
}

/// The app delegate: hands the push token to the app, shows coach
/// notifications while the app is open, and opens Today when one is tapped.
@MainActor
public final class PushAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set by the app once its model exists.
    public weak var app: AppModel?

    public func application(_ application: UIApplication,
                            didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Task { await WorkoutKeeper.shared.stopLeftovers() }
        return true
    }

    public func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard let notifications = app?.notifications else { return }
        Task { await notifications.didRegister(deviceToken: deviceToken) }
    }

    public func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Simulator or no network: nothing to send; the next launch tries again.
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        // Step cues are for a locked phone; the workout screen shows its own.
        if notification.request.content.userInfo["kind"] as? String == WorkoutCues.kind { return [] }
        // The plan is on screen already, or about to be.
        if notification.request.content.userInfo["kind"] as? String == NotificationModel.planReadyKind,
           await app?.showIntake == true { return [] }
        return [.banner, .sound, .list]
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   didReceive response: UNNotificationResponse) async {
        let kind = response.notification.request.content.userInfo["kind"] as? String
        await open(kind: kind)
    }

    /// Coach suggestions and notes live on Today; follows, kudos and
    /// train-together invites on Friends; a new plan in its preview.
    private func open(kind: String?) async {
        guard let app else { return }
        if kind == "social" {
            app.tab = .friends
            await app.social.refresh()
        } else if kind == NotificationModel.planReadyKind {
            app.openBuiltPlan()
        } else {
            app.tab = .today
            await app.coach.refresh()
        }
    }
}
#endif
