#if os(iOS)
import Foundation
import HealthKit
import HyroxCore

/// Keeps the app running with the phone locked, so the guide goes on by
/// itself. From iOS 26 an iPhone can run a workout session, as the Watch does.
/// Off until the person turns it on, because iOS asks for permission. Nothing
/// is saved to Apple Health: the session is thrown away at the end.
@MainActor
final class WorkoutKeeper {
    static let shared = WorkoutKeeper()
    static let setting = "workoutKeepsGoingLocked"

    /// Whether this iPhone can do it at all.
    static var isSupported: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return HKHealthStore.isHealthDataAvailable() }
        #endif
        return false
    }

    private let store = HKHealthStore()
    private var session: AnyObject?
    var isRunning: Bool { session != nil }

    /// Asks once, when the person turns it on. False when they said no.
    func askPermission() async -> Bool {
        guard Self.isSupported else { return false }
        let workout = HKObjectType.workoutType()
        try? await store.requestAuthorization(toShare: [workout], read: [])
        return store.authorizationStatus(for: workout) == .sharingAuthorized
    }

    func start(_ kind: TrainingKind) {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *), Self.isSupported, session == nil, UserDefaults.standard.bool(forKey: Self.setting),
              store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = switch kind {
        case .run: .running
        case .strength: .functionalStrengthTraining
        case .stations: .highIntensityIntervalTraining
        case .recovery, .rest: .flexibility
        }
        configuration.locationType = .indoor
        guard let session = try? HKWorkoutSession(healthStore: store, configuration: configuration) else { return }
        self.session = session
        session.startActivity(with: .now)
        #endif
    }

    func stop() {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *), let session = session as? HKWorkoutSession else { return }
        session.end()
        session.associatedWorkoutBuilder().discardWorkout()
        self.session = nil
        #endif
    }

    /// Ends a session left behind when the app was closed during a workout.
    func stopLeftovers() async {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *), Self.isSupported, session == nil, UserDefaults.standard.bool(forKey: Self.setting),
              let old = try? await store.recoverActiveWorkoutSession(), session == nil else { return }
        old.end()
        old.associatedWorkoutBuilder().discardWorkout()
        #endif
    }
}
#endif
