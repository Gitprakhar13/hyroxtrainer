import Foundation

/// Heart rate zone minutes of one Health workout, for workouts nobody rated.
public struct WorkoutZones: Equatable, Codable, Sendable {
    public var start: Date
    public var end: Date
    /// Minutes in zones 1 to 5.
    public var minutes: [Double]

    public init(start: Date, end: Date, minutes: [Double]) {
        self.start = start
        self.end = end
        self.minutes = minutes
    }

    /// Minutes, each counted by its zone.
    var weighted: Double { zip(1...5, minutes).map { Double($0) * $1 }.reduce(0, +) }
}

/// How much training the week holds: minutes times effort for each workout,
/// against the athlete's own last four weeks.
public struct TrainingLoad: Equatable, Sendable {
    public struct Week: Equatable, Identifiable, Sendable {
        public var start: LocalDay
        public var points: Int
        public var isCurrent: Bool
        public var id: LocalDay { start }
    }

    public struct Workout: Equatable, Identifiable, Sendable {
        public enum Source: Equatable, Sendable { case rated, heartRate, planned }
        public var id: UUID
        public var title: String
        public var kind: TrainingKind
        public var minutes: Int
        /// 1 to 10. Worked back from heart rate when nobody rated it.
        public var effort: Int
        public var points: Int
        public var source: Source

        /// "45 minutes × hard effort (8 of 10)"
        public var detail: String {
            // "(6 of 10)" never breaks over two lines.
            let score = "(\(effort)\u{00A0}of\u{00A0}10)"
            let line = "\(counted(minutes, "minute")) × \(Effort.word(effort).lowercased()) effort \(score)"
            switch source {
            case .rated: return line
            case .heartRate: return line + ", from heart rate"
            case .planned: return line + ", as planned"
            }
        }
    }

    public enum Verdict: Equatable, Sendable { case learning, lighter, usual, bigger }

    /// Eight weeks, oldest first; the last is this one.
    public var weeks: [Week]
    public var points: Int
    /// What the week adds up to once the rest of the plan is done.
    public var planned: Int
    /// The last four weeks' average, give or take a fifth.
    public var usual: ClosedRange<Int>?
    public var workouts: [Workout]
    /// The plan's own lighter weeks: deload and taper.
    public var isPlannedLight: Bool

    public var isEmpty: Bool { weeks.allSatisfy { $0.points == 0 } }

    public var verdict: Verdict {
        guard let usual else { return .learning }
        return planned > usual.upperBound ? .bigger : planned < usual.lowerBound ? .lighter : .usual
    }

    public var headline: String {
        switch verdict {
        case .learning: "Learning how much you usually do"
        case .usual: "This week fits what your body is used to"
        case .bigger: "A bigger week than your body is used to"
        case .lighter: isPlannedLight ? "A lighter week, as planned" : "A lighter week than usual"
        }
    }

    public var detail: String {
        switch verdict {
        case .learning: "Points a week. After three full weeks this shows your usual range."
        case .bigger: "Points a week. Your usual: \(range). Keep the easy days easy."
        default: "Points a week. Your usual: \(range)."
        }
    }

    private var range: String {
        usual.map { "\($0.lowerBound.formatted()) to \($0.upperBound.formatted())" } ?? ""
    }

    /// Half way up the scale, for a workout with no effort at all.
    static let assumedEffort = 5
    /// Rated workouts with heart rate needed before one can stand in for the other.
    static let minForHeartRate = 3

    public static func make(plan: PlanTree?, logs: [WorkoutLog], zones: [WorkoutZones] = [], today: LocalDay = .today,
                            calendar: Calendar = .current) -> TrainingLoad {
        let sessions = plan?.weeks.flatMap(\.sessions) ?? []
        let byId = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let counted = logs.filter { $0.status != .skipped && ($0.durationMinutes ?? 0) > 0 }

        func heart(_ log: WorkoutLog) -> Double? {
            zones.first { log.completedAt >= $0.start && log.completedAt <= $0.end.addingTimeInterval(30 * 60) }
                .map(\.weighted).flatMap { $0 > 0 ? $0 : nil }
        }
        // Their own points for each zone minute, from workouts with both.
        let both = counted.compactMap { log -> (Double, Double)? in
            guard let effort = log.rpe, let heart = heart(log) else { return nil }
            return (Double(effort * (log.durationMinutes ?? 0)), heart)
        }
        let scale = both.count >= minForHeartRate ? both.map(\.0).reduce(0, +) / both.map(\.1).reduce(0, +) : nil

        func workout(_ log: WorkoutLog) -> Workout {
            let minutes = log.durationMinutes ?? 0
            let session = log.sessionId.flatMap { byId[$0] }
            let kind = session?.kind ?? TrainingKind(rawValue: log.kind) ?? .run
            var effort = log.rpe ?? session?.targetRpe ?? assumedEffort
            var points = minutes * effort
            var source: Workout.Source = log.rpe == nil ? .planned : .rated
            if log.rpe == nil, let scale, let heart = heart(log) {
                let estimate = min(Double(minutes * 10), max(Double(minutes), heart * scale))
                effort = min(10, max(1, Int((estimate / Double(minutes)).rounded())))
                points = minutes * effort
                source = .heartRate
            }
            return Workout(id: log.id, title: session?.title ?? kind.label, kind: kind, minutes: minutes, effort: effort,
                           points: points, source: source)
        }

        let monday = LocalDay(FitnessMath.weekStart(today.date(calendar: calendar), calendar: calendar.withMonday), calendar: calendar)
        let dated = counted.map { (day: LocalDay($0.completedAt, calendar: calendar), workout: workout($0)) }
        func total(_ start: LocalDay) -> Int {
            let end = start.adding(days: 7, calendar: calendar)
            return dated.filter { $0.day >= start && $0.day < end }.map(\.workout.points).reduce(0, +)
        }
        let weeks = (0..<8).reversed().map { back -> Week in
            let start = monday.adding(days: -7 * back, calendar: calendar)
            return Week(start: start, points: total(start), isCurrent: back == 0)
        }

        // The usual range needs three full weeks since the first workout.
        let first = dated.map(\.day).min()
        let past = weeks.dropLast().suffix(4).filter { w in first.map { $0 < w.start.adding(days: 7, calendar: calendar) } ?? false }
        var usual: ClosedRange<Int>?
        if past.count >= 3 {
            let mean = Double(past.map(\.points).reduce(0, +)) / Double(past.count)
            if mean > 0 { usual = Int((mean * 0.08).rounded()) * 10...Int((mean * 0.12).rounded()) * 10 }
        }

        let end = monday.adding(days: 7, calendar: calendar)
        let logged = Set(logs.compactMap(\.sessionId))
        let left = sessions.filter {
            $0.status == .planned && $0.kind != .rest && $0.scheduledOn >= today && $0.scheduledOn < end && !logged.contains($0.id)
        }
        let points = weeks.last?.points ?? 0
        let week = plan?.week(for: today)
        let isTaper = week.flatMap { plan?.phase(ofWeek: $0.number) }?.type == "taper"
        return TrainingLoad(
            weeks: Array(weeks), points: points,
            planned: points + left.map { $0.targetMinutes * ($0.targetRpe ?? assumedEffort) }.reduce(0, +),
            usual: usual,
            workouts: dated.filter { $0.day >= monday && $0.day < end }.sorted { $0.day > $1.day }.map(\.workout),
            isPlannedLight: week?.isDeload == true || isTaper)
    }
}

private extension Calendar {
    /// The same days, with weeks that start on Monday.
    var withMonday: Calendar {
        var c = self
        c.firstWeekday = 2
        return c
    }
}
