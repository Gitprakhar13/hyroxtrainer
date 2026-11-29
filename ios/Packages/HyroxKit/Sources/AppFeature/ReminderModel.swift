import Foundation
import HyroxCore
import Observation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Where local notifications go: the system on a phone, a fake in tests.
public protocol ReminderScheduler: Sendable {
    /// nil when the person hasn't been asked yet.
    func isAllowed() async -> Bool?
    /// Shows Apple's prompt; true when allowed.
    func request() async -> Bool
    /// Replaces every pending workout reminder with these.
    func replace(with notes: [ReminderNote]) async
}

/// Workout reminders (HyroxCore Reminders.swift): the settings on Profile
/// and keeping the next 7 days scheduled from the active plan.
@MainActor
@Observable
public final class ReminderModel {
    public private(set) var settings: ReminderSettings
    /// nil until checked; false when notifications are off in iPhone Settings.
    public private(set) var isAllowed: Bool?
    /// What is scheduled now, for tests and the settings sheet.
    public private(set) var scheduled: [ReminderNote] = []
    private let plans: PlanStore
    private let scheduler: (any ReminderScheduler)?
    private let defaults: UserDefaults
    @ObservationIgnored private var lastSignature: String?
    private static let settingsKey = "reminderSettings"
    private static let offerKey = "reminderOfferDismissed"

    public init(plans: PlanStore, scheduler: (any ReminderScheduler)?, defaults: UserDefaults = .standard) {
        self.plans = plans
        self.scheduler = scheduler
        self.defaults = defaults
        settings = defaults.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(ReminderSettings.self, from: $0) } ?? ReminderSettings()
        offerDismissed = defaults.bool(forKey: Self.offerKey)
    }

    public var isAvailable: Bool { scheduler != nil }

    /// The Today card that offers reminders: once, while notifications
    /// haven't been asked for (or reminders are off) and it wasn't dismissed.
    public var shouldOffer: Bool {
        hasChecked && isAvailable && plans.hasOwnPlan && !offerDismissed && (isAllowed == nil || !settings.isOn) && isAllowed != false
    }
    public private(set) var offerDismissed: Bool
    /// Permission has been looked up at least once.
    public private(set) var hasChecked = false

    public func dismissOffer() {
        offerDismissed = true
        defaults.set(true, forKey: Self.offerKey)
    }

    /// "Turn on" on the Today card or in the sheet: Apple's prompt when it
    /// hasn't been shown, then reminders on.
    public func enable() async {
        var new = settings
        new.isOn = true
        await update(new, ask: true)
        dismissOffer()
    }

    /// Changes when anything the reminders depend on changes: the plan,
    /// what's logged or skipped, the day, and the settings.
    public var signature: String {
        guard let plan = plans.activePlan else { return "none|\(settings)" }
        let sessions = plan.weeks.flatMap(\.sessions)
            .map { "\($0.id)\($0.scheduledOn.iso)\($0.status.rawValue)\(plans.isLogged($0.id) ? 1 : 0)" }
            .joined()
        return "\(plan.id)|\(plan.currentVersion)|\(LocalDay.today.iso)|\(settings)|\(sessions.hashValue)"
    }

    /// Settings changed on Profile: saved and rescheduled. Turning
    /// reminders on asks for permission when it hasn't been asked yet.
    public func update(_ new: ReminderSettings, ask: Bool = false) async {
        let new = new.clamped
        let turningOn = new.isOn && !settings.isOn
        settings = new
        if let data = try? JSONEncoder().encode(new) { defaults.set(data, forKey: Self.settingsKey) }
        if turningOn || ask, new.isOn, let scheduler, await scheduler.isAllowed() == nil {
            isAllowed = await scheduler.request()
        }
        await reschedule(force: true)
    }

    /// Keeps the next 7 days scheduled. Never shows the permission prompt:
    /// with notifications not yet allowed, nothing is scheduled.
    public func reschedule(now: Date = .now, force: Bool = false) async {
        guard let scheduler else { return }
        isAllowed = await scheduler.isAllowed()
        hasChecked = true
        let signature = signature
        if !force, signature == lastSignature { return }
        lastSignature = signature
        var notes: [ReminderNote] = []
        if isAllowed == true, let plan = plans.activePlan {
            let logged = Set(plan.weeks.flatMap(\.sessions).map(\.id).filter { plans.isLogged($0) })
            let input = ReminderInput(plan: plan) { logged.contains($0) }
            notes = Reminders.plan(input, settings: settings, now: now)
        }
        scheduled = notes
        await scheduler.replace(with: notes)
    }

    /// Signing out: this phone stops reminding about the person's plan.
    public func clear() async {
        scheduled = []
        lastSignature = nil
        await scheduler?.replace(with: [])
    }

    /// The system's notifications on a phone; none elsewhere.
    public nonisolated static var liveScheduler: (any ReminderScheduler)? {
        #if os(iOS)
        SystemReminderScheduler()
        #else
        nil
        #endif
    }
}

#if os(iOS)
struct SystemReminderScheduler: ReminderScheduler {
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

    func replace(with notes: [ReminderNote]) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Reminders.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        for note in notes {
            let content = UNMutableNotificationContent()
            content.title = note.title
            content.body = note.body
            content.sound = .default
            content.threadIdentifier = "reminders"
            content.userInfo = ["kind": "reminder", "reminder": note.kind.rawValue]
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: note.fireAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: note.id, content: content, trigger: trigger))
        }
    }
}
#endif
