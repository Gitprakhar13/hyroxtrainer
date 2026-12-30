import DesignSystem
import Foundation
import HyroxCore
import Observation
import WatchConnectivity
import WorkoutCore

/// The Watch app's state: the plan the iPhone sent, the workout on now, and
/// finished workouts waiting to reach the iPhone. All of it is saved on the
/// Watch, so nothing here needs the phone nearby.
@MainActor
@Observable
final class WatchModel {
    static let shared = WatchModel()

    /// Nil until the iPhone has sent a plan for the first time.
    private(set) var schedule: WatchSchedule?
    private(set) var live: LiveWorkout?
    /// Finished workouts the iPhone doesn't have yet.
    private(set) var unsent: [WatchWorkout]
    /// Done here, before the iPhone's own list says so.
    private var doneHere: Set<UUID>
    private(set) var isStarting = false

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private lazy var phone = PhoneLink(model: self)
    @ObservationIgnored private var launched = false

    private enum Key {
        static let schedule = "schedule", unsent = "unsent", doneHere = "doneHere"
    }

    private init() {
        schedule = defaults.value(WatchSchedule.self, Key.schedule)
        unsent = defaults.value([WatchWorkout].self, Key.unsent) ?? []
        doneHere = defaults.value(Set<UUID>.self, Key.doneHere) ?? []
    }

    /// Connects to the iPhone and picks up a workout the app was closed in.
    func launch() {
        guard !launched else { return }
        launched = true
        #if DEBUG
        if let demo = WatchDemo.fromLaunchArguments() {
            schedule = demo.schedule
            live = demo.live
            return
        }
        #endif
        phone.activate()
        live = LiveWorkout.restore()
        if live == nil { Task { await HealthRecorder.discardLeftovers() } }
    }

    // MARK: Plan

    /// The iPhone's schedule, with what was done here since.
    private var current: WatchSchedule? {
        guard var schedule else { return nil }
        schedule.doneIds.formUnion(doneHere)
        return schedule
    }

    var today: WatchSchedule.Today? { current?.today(.today) }

    /// The workouts of other days, which can be started too.
    var others: (upcoming: [PlannedSession], earlier: [PlannedSession]) {
        guard let current, current.accountId != nil else { return ([], []) }
        return current.others(.today)
    }

    func isDone(_ session: PlannedSession) -> Bool { current?.doneIds.contains(session.id) ?? false }

    func received(_ new: WatchSchedule) {
        guard new != schedule else { return }
        schedule = new
        ColorTheme.follow(new.theme)
        defaults.save(new, Key.schedule)
        // The iPhone knows about these now. If one is undone there, it
        // should come back here.
        doneHere.subtract(new.doneIds)
        defaults.save(doneHere, Key.doneHere)
    }

    // MARK: Workout

    /// Starts today's session. True once a workout is on.
    @discardableResult
    func startToday(outdoors: Bool) async -> Bool {
        if live != nil { return true }
        guard case .session(let session)? = today else { return false }
        return await start(session, outdoors: outdoors)
    }

    /// Starts any day's session. True once a workout is on.
    @discardableResult
    func start(_ session: PlannedSession, outdoors: Bool) async -> Bool {
        if live != nil { return true }
        guard !isStarting, let accountId = schedule?.accountId else { return false }
        isStarting = true
        defer { isStarting = false }
        // Asked once, before the clock starts, so the question never eats
        // into the workout.
        await HealthRecorder.askPermission()
        live = LiveWorkout(session: session, accountId: accountId, outdoors: outdoors)
        return true
    }

    /// Saves the finished workout and sends it to the iPhone.
    func save(_ workout: WatchWorkout) {
        unsent.append(workout)
        defaults.save(unsent, Key.unsent)
        if let id = workout.request.sessionId {
            doneHere.insert(id)
            defaults.save(doneHere, Key.doneHere)
        }
        close()
        phone.send(unsent)
    }

    /// Takes the workout off the screen without logging it.
    func close() {
        LiveWorkout.forget()
        live = nil
    }

    func delivered(_ id: UUID) {
        unsent.removeAll { $0.id == id }
        defaults.save(unsent, Key.unsent)
    }
}

/// WatchConnectivity on the Watch. Finished workouts are queued by watchOS
/// and delivered whenever the iPhone is back in reach, even with this app closed.
final class PhoneLink: NSObject, WCSessionDelegate {
    private weak var model: WatchModel?

    init(model: WatchModel) {
        self.model = model
    }

    @MainActor
    func activate() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Queues each workout that isn't on its way already.
    @MainActor
    func send(_ workouts: [WatchWorkout]) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let onTheWay = Set(session.outstandingUserInfoTransfers.compactMap { WatchMessage.workout(in: $0.userInfo)?.id })
        for workout in workouts where !onTheWay.contains(workout.id) {
            if let message = try? WatchMessage.pack(workout) { session.transferUserInfo(message) }
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        let schedule = WatchMessage.schedule(in: session.receivedApplicationContext)
        Task { @MainActor in
            guard let model = self.model else { return }
            if let schedule { model.received(schedule) }
            self.send(model.unsent)
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let schedule = WatchMessage.schedule(in: context) else { return }
        Task { @MainActor in self.model?.received(schedule) }
    }

    func session(_ session: WCSession, didFinish transfer: WCSessionUserInfoTransfer, error: Error?) {
        guard error == nil, let id = WatchMessage.workout(in: transfer.userInfo)?.id else { return }
        Task { @MainActor in self.model?.delivered(id) }
    }

    /// A failed transfer is tried again when the iPhone comes back.
    func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in
            if let model = self.model { self.send(model.unsent) }
        }
    }
}

extension UserDefaults {
    func value<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func save(_ value: some Encodable, _ key: String) {
        set(try? JSONEncoder().encode(value), forKey: key)
    }
}
