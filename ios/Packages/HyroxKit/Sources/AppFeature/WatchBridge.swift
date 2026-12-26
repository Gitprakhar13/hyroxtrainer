import DesignSystem
import Foundation
import HyroxCore
import Observation
import WorkoutCore
#if canImport(WatchConnectivity) && os(iOS)
import WatchConnectivity
#endif

/// Carries messages between the iPhone and the Watch. WatchConnectivity on
/// a phone, a fake in tests.
@MainActor
public protocol WatchTransport: AnyObject {
    /// Set by the bridge. Called for each finished workout the Watch sends.
    var onWorkout: ((WatchWorkout) -> Void)? { get set }
    /// Called when the Watch app can take a schedule (connected, installed).
    var onReady: (() -> Void)? { get set }
    /// Replaces the schedule the Watch has. False when it can't be sent yet.
    func send(_ schedule: WatchSchedule) -> Bool
}

/// The iPhone's side of the Watch app: keeps the Watch supplied with the
/// sessions around today, and logs the workouts it sends back.
///
/// A workout is saved on the phone the moment it arrives, because iOS can
/// deliver it while the app is in the background and nobody is signed in
/// yet. It's logged on the next open.
@MainActor
@Observable
public final class WatchBridge {
    private let plans: PlanStore
    @ObservationIgnored private let transport: (any WatchTransport)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var sent: WatchSchedule?
    @ObservationIgnored private var isLogging = false
    private var accountId: UUID?
    static let receivedKey = "watchReceivedWorkouts"

    init(plans: PlanStore, transport: (any WatchTransport)?, defaults: UserDefaults = .standard) {
        self.plans = plans
        self.transport = transport
        self.defaults = defaults
        transport?.onWorkout = { [weak self] workout in
            guard let self else { return }
            receive(workout)
            Task { await self.logReceived() }
        }
        transport?.onReady = { [weak self] in
            guard let self else { return }
            sent = nil
            // Before the sign-in is restored, nobody's plan is known: leave
            // the Watch with what it has.
            if accountId != nil { sendSchedule() }
        }
    }

    // MARK: Plan to the Watch

    /// What the Watch should have now.
    var schedule: WatchSchedule {
        var schedule = accountId.map { WatchSchedule(accountId: $0, plan: plans.activePlan, today: .today, isDone: plans.isLogged) }
            ?? WatchSchedule(accountId: nil)
        schedule.theme = ColorTheme.current.rawValue
        return schedule
    }

    /// Sends the schedule if it changed since last time.
    func sendSchedule() {
        let now = schedule
        guard now != sent, let transport, transport.send(now) else { return }
        sent = now
    }

    func accountChanged(to id: UUID?) {
        accountId = id
        sendSchedule()
    }

    // MARK: Workouts from the Watch

    private(set) var received: [WatchWorkout] {
        get { defaults.data(forKey: Self.receivedKey).flatMap { try? JSONDecoder().decode([WatchWorkout].self, from: $0) } ?? [] }
        set { defaults.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: Self.receivedKey) }
    }

    func receive(_ workout: WatchWorkout) {
        guard !received.contains(where: { $0.id == workout.id }) else { return }
        received.append(workout)
    }

    /// Logs what the Watch sent for the signed-in account. Anything the
    /// server refuses stays for the next open; another account's workouts
    /// wait until that person signs in again.
    func logReceived() async {
        guard let accountId, !isLogging else { return }
        isLogging = true
        defer { isLogging = false }
        for workout in received where workout.accountId == accountId {
            guard self.accountId == accountId else { return }
            if await plans.log(workout.request, idempotencyKey: workout.idempotencyKey) {
                received.removeAll { $0.id == workout.id }
            }
        }
    }

    /// The account was deleted: nothing of it stays on this phone.
    func forgetReceived() {
        received = received.filter { $0.accountId != accountId }
    }

    static var liveTransport: (any WatchTransport)? {
        #if canImport(WatchConnectivity) && os(iOS)
        WCSession.isSupported() ? PhoneWatchSession() : nil
        #else
        nil
        #endif
    }
}

#if canImport(WatchConnectivity) && os(iOS)
/// WatchConnectivity on the iPhone. The schedule goes as application
/// context: only the newest one matters, and it waits for the Watch.
@MainActor
final class PhoneWatchSession: NSObject, WatchTransport {
    var onWorkout: ((WatchWorkout) -> Void)?
    var onReady: (() -> Void)?

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ schedule: WatchSchedule) -> Bool {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let message = try? WatchMessage.pack(schedule) else { return false }
        return (try? session.updateApplicationContext(message)) != nil
    }

    private nonisolated func ready() {
        Task { @MainActor in self.onReady?() }
    }
}

extension PhoneWatchSession: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if state == .activated { ready() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { ready() }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another Watch was paired: connect to that one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let workout = WatchMessage.workout(in: userInfo) else { return }
        // Saved before this returns: iOS may suspend the app right after.
        DispatchQueue.main.sync { MainActor.assumeIsolated { self.onWorkout?(workout) } }
    }
}
#endif
