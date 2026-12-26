import Foundation
import HealthKit
import HyroxCore
import Observation

/// The Apple Health side of a workout: keeps the app running with the wrist
/// down, reads the heart rate, and saves the workout at the end. If Health
/// is turned off or fails, `isRecording` is false and the timer goes on.
@MainActor
@Observable
final class HealthRecorder: NSObject {
    /// The workout as Apple Health saved it.
    struct Recording: Codable {
        var id: UUID
        var averageHeartRate: Double?
        var distanceMeters: Double?
    }

    /// The latest heart rate, in beats a minute. Nil until there is one.
    private(set) var heartRate: Double?
    private(set) var isRecording = false
    let maxHeartRate: Int
    @ObservationIgnored var onPauseRequest: (() -> Void)?
    @ObservationIgnored var onHeartRate: ((Double) -> Void)?

    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var hasStopped = false
    @ObservationIgnored private let configuration: HKWorkoutConfiguration

    private static let store = HKHealthStore()
    private static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
    private static let share: Set<HKSampleType> = [HKQuantityType.workoutType()]
    private static let read: Set<HKObjectType> = [
        HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning),
        HKCharacteristicType(.dateOfBirth),
    ]

    init(kind: TrainingKind, outdoors: Bool) {
        configuration = HKWorkoutConfiguration()
        // Matches how the iPhone reads them back (HealthKitSource.kind).
        configuration.activityType = switch kind {
        case .run: .running
        case .strength: .functionalStrengthTraining
        case .stations: .highIntensityIntervalTraining
        case .recovery, .rest: .flexibility
        }
        configuration.locationType = outdoors ? .outdoor : .indoor
        let born = try? Self.store.dateOfBirthComponents()
        let age = born.flatMap { Calendar.current.date(from: $0) }
            .flatMap { Calendar.current.dateComponents([.year], from: $0, to: .now).year }
        maxHeartRate = FitnessMath.maxHeartRate(age: age)
        super.init()
    }

    #if DEBUG
    func showDemo(heartRate: Double) {
        self.heartRate = heartRate
        isRecording = true
    }
    #endif

    /// Asks once. watchOS doesn't show the question again after an answer.
    static func askPermission() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try? await store.requestAuthorization(toShare: share, read: read)
    }

    // MARK: Running

    func start(at date: Date) {
        guard HKHealthStore.isHealthDataAvailable(),
              let session = try? HKWorkoutSession(healthStore: Self.store, configuration: configuration) else { return }
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: Self.store, workoutConfiguration: configuration)
        attach(session, builder)
        session.startActivity(with: date)
        Task {
            do {
                try await builder.beginCollection(at: date)
                isRecording = true
            } catch {
                isRecording = false
            }
        }
    }

    private func attach(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder) {
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
    }

    /// Takes the recording up again after the app was closed. If watchOS no
    /// longer has it, starts a new one, unless `startedAt` is nil.
    func recover(startedAt: Date?) async {
        if let session = try? await Self.store.recoverActiveWorkoutSession() {
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: Self.store, workoutConfiguration: session.workoutConfiguration)
            attach(session, builder)
            isRecording = true
        } else if startedAt != nil {
            start(at: .now)
        }
    }

    /// Ends a recording that no workout on the Watch belongs to.
    static func discardLeftovers() async {
        guard let session = try? await store.recoverActiveWorkoutSession() else { return }
        session.end()
        session.associatedWorkoutBuilder().discardWorkout()
    }

    func setPaused(_ paused: Bool) {
        guard let session else { return }
        if paused, session.state == .running { session.pause() }
        if !paused, session.state == .paused { session.resume() }
    }

    // MARK: Ending

    /// Saves the workout to Apple Health. Nil if it couldn't be.
    func finish(at end: Date) async -> Recording? {
        guard let session, let builder else { return nil }
        // Stopping lets the last heart rates come in before it's saved.
        session.stopActivity(with: end)
        for _ in 0..<40 where !hasStopped { try? await Task.sleep(for: .milliseconds(50)) }
        defer {
            session.end()
            isRecording = false
            self.session = nil
            self.builder = nil
        }
        do {
            try await builder.endCollection(at: end)
            guard let saved = try await builder.finishWorkout() else { return nil }
            return Recording(
                id: saved.uuid,
                averageHeartRate: saved.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?
                    .doubleValue(for: Self.beatsPerMinute),
                distanceMeters: saved.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?
                    .doubleValue(for: .meter()))
        } catch {
            return nil
        }
    }

    func discard() {
        session?.end()
        builder?.discardWorkout()
        session = nil
        builder = nil
        isRecording = false
    }
}

extension HealthRecorder: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ session: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .stopped || toState == .ended else { return }
        Task { @MainActor in self.hasStopped = true }
    }

    nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.isRecording = false }
    }

    nonisolated func workoutSession(_ session: HKWorkoutSession, didGenerate event: HKWorkoutEvent) {
        guard event.type == .pauseOrResumeRequest else { return }
        Task { @MainActor in self.onPauseRequest?() }
    }

    nonisolated func workoutBuilder(_ builder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let type = HKQuantityType(.heartRate)
        guard types.contains(type), let latest = builder.statistics(for: type)?.mostRecentQuantity() else { return }
        let rate = latest.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        Task { @MainActor in
            self.heartRate = rate
            self.onHeartRate?(rate)
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ builder: HKLiveWorkoutBuilder) {}
}
