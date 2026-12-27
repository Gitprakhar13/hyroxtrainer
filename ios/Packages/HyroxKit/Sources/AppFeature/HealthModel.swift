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
    /// Workouts without their effort score (that takes extra reads; ask
    /// `effort(for:)` only for the ones being logged).
    func workouts(from: Date, to: Date) async throws -> [HealthWorkout]
    /// Apple's effort score for one workout from the last `workouts` call.
    func effort(for workout: HealthWorkout) async -> Int?
    /// One summary per day for the coach upload, oldest first.
    func dailyMetrics(days: Int) async throws -> [DailyMetrics]
}

public extension HealthSource {
    func effort(for workout: HealthWorkout) async -> Int? { workout.effort }
    func dailyMetrics(days: Int) async throws -> [DailyMetrics] { [] }
}

/// Apple Health in the app: connect once, then Progress shows cardio
/// trends, and Watch workouts count toward the plan. Health data stays on
/// this phone; only the matched workout's minutes go into a log.
///
/// Reads are rationed (iOS shows people how often an app reads Health):
/// the 12-week trends at most every 6 hours, new Watch workouts at most
/// every 15 minutes, and the coach's daily summary at most hourly. A pull
/// to refresh shortens those to 5 minutes. Effort scores are read only for
/// workouts being logged, and a workout is handled only once.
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
    private let now: () -> Date
    private static let connectedKey = "healthConnected"
    private static let handledKey = "healthHandledWorkouts"
    private static let workoutsCheckedKey = "healthWorkoutsCheckedAt"

    static let snapshotMaxAge: TimeInterval = 6 * 3600
    static let workoutCheckEvery: TimeInterval = 15 * 60
    static let dailyMaxAge: TimeInterval = 3600
    /// A pull to refresh still waits this long between reads.
    static let forcedMinGap: TimeInterval = 5 * 60
    /// The coach asks for up to 60 days; one read covers every caller.
    /// (60 days of baseline and today.)
    static let dailyWindow = 61

    private var daily: (days: [DailyMetrics], at: Date)?
    /// New workouts were logged: the trends are worth reading again.
    private var trendsStale = false
    private var lastSnapshotTry: Date?

    public init(source: (any HealthSource)?, cache: PlanCache = PlanCache(), defaults: UserDefaults = .standard,
                now: @escaping () -> Date = { .now }) {
        self.source = source
        self.cache = cache
        self.defaults = defaults
        self.now = now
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

    /// Apple Health is on this phone and was never asked for.
    public var canConnect: Bool { state == .notConnected }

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
            daily = nil
            lastSnapshotTry = nil
            await refresh(force: true)
        } catch {
            state = .failed("Couldn't connect to Apple Health. \(error.localizedDescription)")
        }
    }

    /// Reads the 12-week trends when they're older than 6 hours, or when
    /// new workouts came in. `force` (pull to refresh) allows a read after
    /// 5 minutes.
    public func refresh(force: Bool = false) async {
        guard let source, isConnected else { return }
        if let current = snapshot {
            let age = now().timeIntervalSince(current.updatedAt)
            let due = age >= Self.snapshotMaxAge || ((force || trendsStale) && age >= Self.forcedMinGap)
            guard due else { return }
        } else if let tried = lastSnapshotTry, now().timeIntervalSince(tried) < Self.forcedMinGap {
            return
        }
        lastSnapshotTry = now()
        do {
            var snapshot = try await source.snapshot(weeks: 12)
            snapshot.updatedAt = now()
            trendsStale = false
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
    ///
    /// Checks at most every 15 minutes (5 with `force`), and skips
    /// workouts it already handled, so their effort isn't read again.
    public func logMatchedWorkouts(_ plans: PlanStore, today: LocalDay = .today, calendar: Calendar = .current,
                                   force: Bool = false) async {
        guard let source, isConnected, let week = plans.activePlan?.week(for: today) else { return }
        let checked = defaults.object(forKey: Self.workoutsCheckedKey) as? Date
        if let checked {
            let gap = now().timeIntervalSince(checked)
            guard gap >= (force ? Self.forcedMinGap : Self.workoutCheckEvery) || gap < 0 else { return }
        }
        let open = week.sessions.filter { $0.status == .planned && $0.scheduledOn <= today && !plans.isLogged($0.id) }
        let from = week.startDate.date(calendar: calendar)
        let to = today.adding(days: 1, calendar: calendar).date(calendar: calendar)
        guard let all = try? await source.workouts(from: from, to: to) else { return }
        // Our Watch app sends its own workouts, with splits (WatchBridge).
        let fetched = all.filter { $0.isFromWatchApp != true }
        defaults.set(now(), forKey: Self.workoutsCheckedKey)
        var handled = handledWorkouts
        let workouts = fetched.filter { $0.id.map { !handled.contains($0) } ?? true }
        guard !workouts.isEmpty else { return }
        // One already logged with the timer or by hand is not a second session:
        // it may have been another day's workout, done today.
        let before = plans.loggedAt
        let free = workouts.filter { !FitnessMath.isLogged($0, at: before) }
        var matched: [HealthWorkout] = []
        for session in open {
            guard let workout = FitnessMath.match(kind: session.kind, targetMinutes: session.targetMinutes,
                                                  on: session.scheduledOn, in: free.filter { !matched.contains($0) },
                                                  calendar: calendar) else { continue }
            matched.append(workout)
            if await log(workout, sessionId: session.id, kind: session.kind.rawValue, in: plans), let id = workout.id {
                handled.append(id)
            }
        }
        let extra = FitnessMath.unplanned(workouts, matched: matched, loggedAt: plans.loggedAt)
        for workout in workouts where !matched.contains(workout) {
            if extra.contains(workout), let kind = workout.trainingKind {
                if await log(workout, sessionId: nil, kind: kind.rawValue, in: plans), let id = workout.id { handled.append(id) }
            } else if let id = workout.id, workout.end < now().addingTimeInterval(-24 * 3600) {
                // Not training, or already logged by hand: no need to look again.
                // (A workout from today may still match a session moved onto today.)
                handled.append(id)
            }
        }
        handledWorkouts = handled
        if !matched.isEmpty || !extra.isEmpty { trendsStale = true }
    }

    /// Health workout ids already logged or passed over, newest last.
    private var handledWorkouts: [String] {
        get { defaults.stringArray(forKey: Self.handledKey) ?? [] }
        set { defaults.set(Array(newValue.suffix(300)), forKey: Self.handledKey) }
    }

    private func log(_ workout: HealthWorkout, sessionId: UUID?, kind: String, in plans: PlanStore) async -> Bool {
        guard let source else { return false }
        var workout = workout
        if workout.effort == nil { workout.effort = await source.effort(for: workout) }
        return await plans.log(request(for: workout, sessionId: sessionId, kind: kind),
                               idempotencyKey: workout.id.map { "hk-\($0)" })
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
    /// One read serves every caller for an hour, or for 5 minutes on a pull
    /// to refresh (`force`), as when last night's sleep arrives late.
    public func dailyMetrics(days: Int, today: LocalDay = .today, force: Bool = false) async -> [DailyMetrics] {
        guard let source, isConnected else { return [] }
        let all: [DailyMetrics]
        if let daily, now().timeIntervalSince(daily.at) < (force ? Self.forcedMinGap : Self.dailyMaxAge), now() >= daily.at {
            all = daily.days
        } else {
            guard let fresh = try? await source.dailyMetrics(days: max(days, Self.dailyWindow)) else { return [] }
            daily = (fresh, now())
            all = fresh
        }
        let from = today.adding(days: -(days - 1))
        return all.filter { $0.date >= from }
    }

    /// Asks again so Apple's sheet offers anything added since the first
    /// connect (sleep and active energy for the coach).
    public func requestCoachAccess() async {
        guard let source, isConnected else { return }
        try? await source.requestAccess()
        daily = nil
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
    /// The last `workouts` call's workouts by id, so `effort(for:)` needn't
    /// look the workout up again.
    private var recent: [String: HKWorkout] = [:]
    private let lock = NSLock()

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

        let age = (try? store.dateOfBirthComponents()).flatMap { dob -> Int? in
            guard let date = Calendar.current.date(from: dob) else { return nil }
            return Calendar.current.dateComponents([.year], from: date, to: .now).year
        }
        s.maxHeartRate = FitnessMath.maxHeartRate(age: age)
        s.referenceHeartRate = Int((Double(s.maxHeartRate) * 0.78).rounded())

        let all = try await workouts(from: start, to: end)
        s.paceAtReferenceHR = FitnessMath.paceAtHeartRate(all, referenceHR: s.referenceHeartRate)
        // Zones from heart rate during the last 8 weeks of workouts, in one read.
        let zoneStart = Calendar.current.date(byAdding: .weekOfYear, value: -8, to: end) ?? start
        let windows = all.filter { $0.start >= zoneStart && $0.kind != .other }
            .map { HKQuery.predicateForSamples(withStart: $0.start, end: $0.end) }
        var heart: [(Date, Double)] = []
        if !windows.isEmpty {
            heart = try await samples(.heartRate, bpm, NSCompoundPredicate(orPredicateWithSubpredicates: windows))
        }
        s.zones = FitnessMath.zoneWeeks(heart, maxHR: s.maxHeartRate)
        // Runs alone, for Progress > Easy running (strength and station days
        // are meant to be hard, so they'd hide whether runs were easy).
        let runs = all.filter { $0.start >= zoneStart && $0.kind == .run }
        let runHeart = heart.filter { sample in runs.contains { sample.0 >= $0.start && sample.0 <= $0.end } }
        s.runZones = FitnessMath.zoneWeeks(runHeart, maxHR: s.maxHeartRate)
        // Each workout's zones, for the training load of those nobody rated.
        s.workoutZones = all.filter { $0.start >= zoneStart && $0.kind != .other }.compactMap { w in
            let mine = heart.filter { $0.0 >= w.start && $0.0 <= w.end }
            guard !mine.isEmpty else { return nil }
            var minutes = Array(repeating: 0.0, count: 5)
            for week in FitnessMath.zoneWeeks(mine, maxHR: s.maxHeartRate) {
                for i in minutes.indices { minutes[i] += week.minutes[i] }
            }
            return WorkoutZones(start: w.start, end: w.end, minutes: minutes)
        }
        s.updatedAt = .now
        return s
    }

    func workouts(from: Date, to: Date) async throws -> [HealthWorkout] {
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate)])
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let found = try await query.result(for: store)
        lock.withLock { for w in found { recent[w.uuid.uuidString.lowercased()] = w } }
        let watchApp = Bundle.main.bundleIdentifier.map { "\($0).watchkitapp" }
        return found.map { w in
            var workout = HealthWorkout(
                start: w.startDate, end: w.endDate, kind: Self.kind(w.workoutActivityType),
                distanceMeters: w.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter()),
                averageHeartRate: w.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?.doubleValue(for: bpm),
                id: w.uuid.uuidString.lowercased())
            workout.isFromWatchApp = w.sourceRevision.source.bundleIdentifier == watchApp
            return workout
        }
    }

    func effort(for workout: HealthWorkout) async -> Int? {
        guard let id = workout.id, let hk = lock.withLock({ recent[id] }) else { return nil }
        return await effort(for: hk)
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
            hrv: FitnessMath.whileAsleep(hrv, sleep: sleep, calendar: calendar),
            sleep: FitnessMath.sleepNights(sleep, calendar: calendar)
                .filter { $0.key >= LocalDay(start, calendar: calendar) && $0.key <= LocalDay(end, calendar: calendar) },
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
        try await samples(id, unit, HKQuery.predicateForSamples(withStart: from, end: to))
    }

    private func samples(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ predicate: NSPredicate) async throws -> [(Date, Double)] {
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
