import Foundation
import HyroxCore
import Observation
#if canImport(HealthKit) && os(iOS)
import HealthKit
#endif

/// What the app reads from Apple Health. HealthKit on a phone, a fake in
/// tests, nothing on the Mac.
public protocol HealthSource: Sendable {
    var isAvailable: Bool { get }
    func requestAccess() async throws
    func snapshot(weeks: Int) async throws -> FitnessSnapshot
    func workouts(from: Date, to: Date) async throws -> [HealthWorkout]
    /// One summary per day for the coach upload, oldest first.
    func dailyMetrics(days: Int) async throws -> [DailyMetrics]
}

public extension HealthSource {
    func dailyMetrics(days: Int) async throws -> [DailyMetrics] { [] }
}

/// Apple Health in the app: connect once, then Progress shows cardio
/// trends, and Watch workouts count toward the plan. Health data stays on
/// this phone; only the matched workout's minutes go into a log.
@MainActor
@Observable
public final class HealthModel {
    public enum State: Equatable {
        case unavailable, notConnected, loading
        case ready(FitnessSnapshot)
        case failed(String)
    }

    public private(set) var state: State
    private let source: (any HealthSource)?
    private let cache: PlanCache
    private let defaults: UserDefaults
    private static let connectedKey = "healthConnected"

    public init(source: (any HealthSource)?, cache: PlanCache = PlanCache(), defaults: UserDefaults = .standard) {
        self.source = source
        self.cache = cache
        self.defaults = defaults
        if source?.isAvailable != true {
            state = .unavailable
        } else if defaults.bool(forKey: Self.connectedKey) {
            state = cache.load(FitnessSnapshot.self, "fitness").map(State.ready) ?? .loading
        } else {
            state = .notConnected
        }
    }

    public var isConnected: Bool {
        switch state {
        case .ready, .loading, .failed: true
        case .unavailable, .notConnected: false
        }
    }

    public var snapshot: FitnessSnapshot? {
        if case .ready(let s) = state { return s }
        return nil
    }

    /// Shows Apple's permission sheet. HealthKit never says what was
    /// allowed, so anything missing just shows as empty.
    public func connect() async {
        guard let source, source.isAvailable else { return }
        do {
            try await source.requestAccess()
            defaults.set(true, forKey: Self.connectedKey)
            state = .loading
            await refresh()
        } catch {
            state = .failed("Couldn't connect to Apple Health. \(error.localizedDescription)")
        }
    }

    public func refresh() async {
        guard let source, isConnected else { return }
        do {
            let snapshot = try await source.snapshot(weeks: 12)
            cache.save(snapshot, "fitness")
            state = .ready(snapshot)
        } catch {
            if snapshot == nil { state = .failed(error.localizedDescription) }
        }
    }

    /// Logs this week's planned sessions that a Health workout already
    /// covers (same kind and day, at least half the time), then any other
    /// Health workouts this week as extra training, so the coach sees the
    /// real load. Apple's effort score, when there is one, becomes the RPE.
    public func logMatchedWorkouts(_ plans: PlanStore, today: LocalDay = .today, calendar: Calendar = .current) async {
        guard let source, isConnected, let week = plans.activePlan?.week(for: today) else { return }
        let open = week.sessions.filter { $0.status == .planned && $0.scheduledOn <= today && !plans.isLogged($0.id) }
        let from = week.startDate.date(calendar: calendar)
        let to = today.adding(days: 1, calendar: calendar).date(calendar: calendar)
        guard let workouts = try? await source.workouts(from: from, to: to), !workouts.isEmpty else { return }
        var matched: [HealthWorkout] = []
        for session in open {
            guard let workout = FitnessMath.match(kind: session.kind, targetMinutes: session.targetMinutes,
                                                  on: session.scheduledOn, in: workouts.filter { !matched.contains($0) },
                                                  calendar: calendar) else { continue }
            matched.append(workout)
            _ = await plans.log(request(for: workout, sessionId: session.id, kind: session.kind.rawValue),
                                idempotencyKey: workout.id.map { "hk-\($0)" })
        }
        let extra = FitnessMath.unplanned(workouts, matched: matched, loggedAt: plans.weekLogs.map(\.completedAt))
        for workout in extra {
            guard let kind = workout.trainingKind else { continue }
            _ = await plans.log(request(for: workout, sessionId: nil, kind: kind.rawValue),
                                idempotencyKey: workout.id.map { "hk-\($0)" })
        }
    }

    private func request(for workout: HealthWorkout, sessionId: UUID?, kind: String) -> CreateLogRequest {
        CreateLogRequest(
            sessionId: sessionId, completedAt: workout.end, kind: kind, status: .completed,
            durationMinutes: min(600, Int(workout.minutes.rounded())), rpe: workout.effort,
            notes: sessionId == nil ? "Extra workout from Apple Health" : "From Apple Health",
            avgHr: workout.averageHeartRate.map { Int($0.rounded()) },
            distanceM: workout.distanceMeters.map { Int($0.rounded()) }, source: "healthkit")
    }

    /// The last `days` of daily summaries, for the coach upload and the
    /// on-phone readiness. Empty when Health isn't connected.
    public func dailyMetrics(days: Int) async -> [DailyMetrics] {
        guard let source, isConnected else { return [] }
        return (try? await source.dailyMetrics(days: days)) ?? []
    }

    /// Asks again so Apple's sheet offers anything added since the first
    /// connect (sleep and active energy for the coach).
    public func requestCoachAccess() async {
        guard let source, isConnected else { return }
        try? await source.requestAccess()
    }

    public static func live() -> HealthModel {
        #if canImport(HealthKit) && os(iOS)
        HealthModel(source: HealthKitSource())
        #else
        HealthModel(source: nil)
        #endif
    }
}

#if canImport(HealthKit) && os(iOS)
/// HealthKit reads: VO2 max, resting heart rate, HRV, heart rate during
/// workouts, and workouts with their distance and average heart rate.
final class HealthKitSource: HealthSource, @unchecked Sendable {
    private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [
            HKQuantityType(.vo2Max), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning), HKObjectType.workoutType(),
            HKCharacteristicType(.dateOfBirth), HKCategoryType(.sleepAnalysis), HKQuantityType(.activeEnergyBurned)]
        if #available(iOS 18.0, *) {
            // How hard a workout felt: the athlete's rating on the Watch, or Apple's estimate.
            types.insert(HKQuantityType(.workoutEffortScore))
            types.insert(HKQuantityType(.estimatedWorkoutEffortScore))
        }
        return types
    }

    func requestAccess() async throws {
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    func snapshot(weeks: Int) async throws -> FitnessSnapshot {
        let end = Date.now
        let start = Calendar.current.date(byAdding: .weekOfYear, value: -weeks, to: end) ?? end
        let bpm = HKUnit.count().unitDivided(by: .minute())
        var s = FitnessSnapshot()
        s.vo2Max = FitnessMath.weekly(try await samples(.vo2Max, HKUnit(from: "ml/kg*min"), start, end))
        s.restingHeartRate = FitnessMath.weekly(try await samples(.restingHeartRate, bpm, start, end))
        s.hrv = FitnessMath.weekly(try await samples(.heartRateVariabilitySDNN, .secondUnit(with: .milli), start, end))

        let age = (try? store.dateOfBirthComponents()).flatMap { dob -> Int? in
            guard let date = Calendar.current.date(from: dob) else { return nil }
            return Calendar.current.dateComponents([.year], from: date, to: .now).year
        }
        s.maxHeartRate = FitnessMath.maxHeartRate(age: age)
        s.referenceHeartRate = Int((Double(s.maxHeartRate) * 0.78).rounded())

        let all = try await workouts(from: start, to: end)
        s.paceAtReferenceHR = FitnessMath.paceAtHeartRate(all, referenceHR: s.referenceHeartRate)
        // Zones from heart rate during the last 8 weeks of workouts.
        let zoneStart = Calendar.current.date(byAdding: .weekOfYear, value: -8, to: end) ?? start
        var heart: [(Date, Double)] = []
        for w in all where w.start >= zoneStart && w.kind != .other {
            heart += try await samples(.heartRate, bpm, w.start, w.end)
        }
        s.zones = FitnessMath.zoneWeeks(heart, maxHR: s.maxHeartRate)
        s.updatedAt = .now
        return s
    }

    func workouts(from: Date, to: Date) async throws -> [HealthWorkout] {
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate)])
        let bpm = HKUnit.count().unitDivided(by: .minute())
        var out: [HealthWorkout] = []
        for w in try await query.result(for: store) {
            out.append(HealthWorkout(
                start: w.startDate, end: w.endDate, kind: Self.kind(w.workoutActivityType),
                distanceMeters: w.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter()),
                averageHeartRate: w.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?.doubleValue(for: bpm),
                id: w.uuid.uuidString.lowercased(), effort: await effort(for: w)))
        }
        return out
    }

    /// Apple's effort score for a workout (1 to 10): the athlete's own
    /// rating first, else Apple's estimate. iOS 18 and later.
    private func effort(for workout: HKWorkout) async -> Int? {
        guard #available(iOS 18.0, *) else { return nil }
        let related = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
        for id in [HKQuantityTypeIdentifier.workoutEffortScore, .estimatedWorkoutEffortScore] {
            let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: related)],
                                                sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
            if let sample = try? await query.result(for: store).first {
                return Int(sample.quantity.doubleValue(for: .appleEffortScore()).rounded())
            }
        }
        return nil
    }

    func dailyMetrics(days: Int) async throws -> [DailyMetrics] {
        let calendar = Calendar.current
        let end = Date.now
        let start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -(days - 1), to: end) ?? end)
        let bpm = HKUnit.count().unitDivided(by: .minute())
        // A type the person didn't allow just comes back empty.
        let resting = (try? await samples(.restingHeartRate, bpm, start, end)) ?? []
        let hrv = (try? await samples(.heartRateVariabilitySDNN, .secondUnit(with: .milli), start, end)) ?? []
        let vo2 = (try? await samples(.vo2Max, HKUnit(from: "ml/kg*min"), start, end)) ?? []
        let energy = (try? await samples(.activeEnergyBurned, .kilocalorie(), start, end)) ?? []
        let sleep = (try? await sleepIntervals(start.addingTimeInterval(-12 * 3600), end)) ?? []
        return FitnessMath.dailyMetrics(
            restingHR: FitnessMath.daily(resting, .mean, calendar: calendar),
            hrv: FitnessMath.daily(hrv, .mean, calendar: calendar),
            sleep: FitnessMath.sleepMinutes(sleep, calendar: calendar).filter { $0.key >= LocalDay(start, calendar: calendar) },
            vo2Max: FitnessMath.daily(vo2, .last, calendar: calendar),
            activeEnergy: FitnessMath.daily(energy, .sum, calendar: calendar))
    }

    private func sleepIntervals(_ from: Date, _ to: Date) async throws -> [(Date, Date)] {
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        let asleep: Set<Int> = [HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue, HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                                HKCategoryValueSleepAnalysis.asleepDeep.rawValue, HKCategoryValueSleepAnalysis.asleepREM.rawValue]
        return try await query.result(for: store).filter { asleep.contains($0.value) }.map { ($0.startDate, $0.endDate) }
    }

    private func samples(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ from: Date, _ to: Date) async throws -> [(Date, Double)] {
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: predicate)],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).map { ($0.startDate, $0.quantity.doubleValue(for: unit)) }
    }

    static func kind(_ type: HKWorkoutActivityType) -> HealthWorkout.Kind {
        switch type {
        case .running: .run
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining: .strength
        case .highIntensityIntervalTraining, .crossTraining, .mixedCardio, .rowing, .stairClimbing: .stations
        case .walking, .cycling, .yoga, .flexibility, .cooldown, .pilates, .swimming, .elliptical: .recovery
        default: .other
        }
    }
}
#endif
