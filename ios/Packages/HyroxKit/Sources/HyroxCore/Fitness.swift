import Foundation

/// Cardio and endurance stats from Apple Health (phone and Watch), shaped
/// for Progress. Built from plain samples so the maths is testable without
/// HealthKit.
public struct FitnessSnapshot: Equatable, Sendable, Codable {
    public struct Point: Equatable, Sendable, Codable, Identifiable {
        public var date: Date
        public var value: Double
        public var id: Date { date }
        public init(date: Date, value: Double) { self.date = date; self.value = value }
    }

    /// Minutes per heart rate zone (1 to 5) in one week.
    public struct ZoneWeek: Equatable, Sendable, Codable, Identifiable {
        public var weekStart: Date
        public var minutes: [Double]
        public var id: Date { weekStart }
        public init(weekStart: Date, minutes: [Double]) { self.weekStart = weekStart; self.minutes = minutes }
    }

    /// ml/kg/min, weekly averages.
    public var vo2Max: [Point] = []
    /// bpm, weekly averages.
    public var restingHeartRate: [Point] = []
    /// HRV (SDNN) in ms, weekly averages.
    public var hrv: [Point] = []
    public var zones: [ZoneWeek] = []
    /// The same, from runs only (Progress > Easy running). Optional so
    /// snapshots cached before it existed still decode.
    public var runZones: [ZoneWeek]?
    /// Zone minutes of each workout of the last 8 weeks, for the training
    /// load of those nobody rated. Optional for the same reason.
    public var workoutZones: [WorkoutZones]?
    /// Estimated pace at the reference heart rate, s/km, weekly. Lower is fitter.
    public var paceAtReferenceHR: [Point] = []
    public var referenceHeartRate: Int = 150
    public var maxHeartRate: Int = 190
    public var updatedAt: Date = .now

    public init() {}

    public var isEmpty: Bool {
        vo2Max.isEmpty && restingHeartRate.isEmpty && hrv.isEmpty && zones.isEmpty && paceAtReferenceHR.isEmpty
    }
}

/// One workout from Health, as the app needs it.
public struct HealthWorkout: Equatable, Sendable, Codable {
    public enum Kind: String, Codable, Sendable { case run, strength, stations, recovery, other }

    public var start: Date
    public var end: Date
    public var kind: Kind
    public var distanceMeters: Double?
    public var averageHeartRate: Double?
    /// Health's id for the workout, so logging it twice is a no-op.
    public var id: String?
    /// Apple's effort score, 1 to 10 (the athlete's rating on the Watch, or
    /// Apple's estimate), used as the log's RPE.
    public var effort: Int?
    /// Recorded by our own Watch app, which logs it with its splits, so the
    /// Health import leaves it alone. Nil in snapshots saved before the
    /// Watch app.
    public var isFromWatchApp: Bool?

    public init(start: Date, end: Date, kind: Kind, distanceMeters: Double? = nil, averageHeartRate: Double? = nil,
                id: String? = nil, effort: Int? = nil) {
        self.start = start
        self.end = end
        self.kind = kind
        self.distanceMeters = distanceMeters
        self.averageHeartRate = averageHeartRate
        self.id = id
        self.effort = effort.flatMap { (1...10).contains($0) ? $0 : nil }
    }

    public var minutes: Double { end.timeIntervalSince(start) / 60 }

    /// The plan's kind this workout counts as.
    public var trainingKind: TrainingKind? {
        switch kind {
        case .run: .run
        case .strength: .strength
        case .stations: .stations
        case .recovery: .recovery
        case .other: nil
        }
    }
}

public enum FitnessMath {
    /// Five zones as fractions of max heart rate: 50-60, 60-70, 70-80, 80-90, 90+.
    public static func zone(for bpm: Double, max: Int) -> Int? {
        let f = bpm / Double(max)
        switch f {
        case ..<0.5: return nil
        case ..<0.6: return 1
        case ..<0.7: return 2
        case ..<0.8: return 3
        case ..<0.9: return 4
        default: return 5
        }
    }

    /// 220 minus age, the common estimate; 190 when age is unknown.
    public static func maxHeartRate(age: Int?) -> Int {
        guard let age, age > 10, age < 100 else { return 190 }
        return 220 - age
    }

    /// Weekly averages, oldest first. Weeks start on Monday.
    public static func weekly(_ samples: [(Date, Double)], calendar: Calendar = .mondayFirst) -> [FitnessSnapshot.Point] {
        let groups = Dictionary(grouping: samples) { weekStart($0.0, calendar: calendar) }
        return groups.map { week, items in
            FitnessSnapshot.Point(date: week, value: items.map(\.1).reduce(0, +) / Double(items.count))
        }
        .sorted { $0.date < $1.date }
    }

    /// Minutes in each zone per week, from heart rate samples. Each sample
    /// counts until the next one, at most a minute (Watch samples are
    /// seconds apart during a workout, minutes apart otherwise).
    public static func zoneWeeks(_ samples: [(Date, Double)], maxHR: Int,
                                 calendar: Calendar = .mondayFirst) -> [FitnessSnapshot.ZoneWeek] {
        let sorted = samples.sorted { $0.0 < $1.0 }
        var byWeek: [Date: [Double]] = [:]
        for (i, sample) in sorted.enumerated() {
            guard let zone = zone(for: sample.1, max: maxHR) else { continue }
            let next = i + 1 < sorted.count ? sorted[i + 1].0 : sample.0.addingTimeInterval(5)
            let seconds = min(60, max(0, next.timeIntervalSince(sample.0)))
            let week = weekStart(sample.0, calendar: calendar)
            var minutes = byWeek[week] ?? Array(repeating: 0, count: 5)
            minutes[zone - 1] += seconds / 60
            byWeek[week] = minutes
        }
        return byWeek.map { FitnessSnapshot.ZoneWeek(weekStart: $0.key, minutes: $0.value) }.sorted { $0.weekStart < $1.weekStart }
    }

    /// Pace you'd hold at `referenceHR`, from each run's pace and average
    /// heart rate (speed per heartbeat, scaled). An estimate, but it falls
    /// as your aerobic engine improves.
    public static func paceAtHeartRate(_ runs: [HealthWorkout], referenceHR: Int,
                                       calendar: Calendar = .mondayFirst) -> [FitnessSnapshot.Point] {
        let points: [(Date, Double)] = runs.compactMap { run in
            guard run.kind == .run, let meters = run.distanceMeters, meters >= 1000,
                  let hr = run.averageHeartRate, hr > 90, run.minutes >= 10 else { return nil }
            let speed = meters / (run.minutes * 60)            // m/s
            let perBeat = speed / hr                          // m/s per bpm
            let pace = 1000 / (perBeat * Double(referenceHR)) // s/km
            return (run.start, pace)
        }
        return weekly(points, calendar: calendar)
    }

    /// Change from the first to the last point, or nil with fewer than two.
    public static func change(_ points: [FitnessSnapshot.Point]) -> Double? {
        guard points.count >= 2, let first = points.first, let last = points.last else { return nil }
        return last.value - first.value
    }

    /// The Health workout that best matches a planned session on its day:
    /// same kind, at least half the planned time.
    public static func match(kind: TrainingKind, targetMinutes: Int, on day: LocalDay,
                             in workouts: [HealthWorkout], calendar: Calendar = .current) -> HealthWorkout? {
        workouts
            .filter { LocalDay($0.start, calendar: calendar) == day && $0.trainingKind == kind
                && $0.minutes >= Double(targetMinutes) * 0.5 }
            .max { $0.minutes < $1.minutes }
    }

    /// Health workouts the plan doesn't know about yet, to log as extra
    /// training so the coach sees the real load: not matched to a planned
    /// session, not already logged (a log finishing during it or within 30
    /// minutes of its end), at least 10 minutes, and a kind the coach counts.
    public static func unplanned(_ workouts: [HealthWorkout], matched: [HealthWorkout],
                                 loggedAt: [Date]) -> [HealthWorkout] {
        workouts.filter { w in
            w.trainingKind != nil && w.minutes >= 10
                && !matched.contains(w)
                && !isLogged(w, at: loggedAt)
        }
    }

    /// A log finished during the workout or within 30 minutes of its end.
    public static func isLogged(_ w: HealthWorkout, at loggedAt: [Date]) -> Bool {
        loggedAt.contains { $0 >= min(w.start, w.end.addingTimeInterval(-30 * 60)) && $0 <= w.end.addingTimeInterval(30 * 60) }
    }

    static func weekStart(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }
}

public extension Calendar {
    static var mondayFirst: Calendar {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = .current
        return c
    }
}
