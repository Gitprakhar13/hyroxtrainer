import Foundation

/// The last two weeks of sleep against a goal the person chose: hours, the
/// shortfall and a steady bedtime. Stages are not scored, because watches
/// often get them wrong.
public struct SleepSummary: Equatable, Sendable {
    public struct Night: Equatable, Identifiable, Sendable {
        /// The morning it ended on.
        public var day: LocalDay
        public var minutes: Int
        /// Fell asleep and woke up, in minutes after noon the day before.
        public var asleep: Double?
        public var awake: Double?
        public var metGoal: Bool
        public var id: LocalDay { day }
    }

    public static let defaultGoal = 450
    public static let goalRange = 420...600
    public static let goalStep = 15
    /// Bedtimes within this many minutes are steady.
    public static let steadyMinutes = 60

    public var goal: Int
    /// Up to 14 nights, oldest first.
    public var nights: [Night]
    /// The nights of the last 7 days.
    public var week: [Night]
    public var averageMinutes: Int?
    public var shortfallMinutes: Int
    /// Between the earliest and latest bedtime this week.
    public var bedtimeSpread: Int?

    public var nightsOnGoal: Int { week.filter(\.metGoal).count }
    public var isSteady: Bool { bedtimeSpread.map { $0 <= Self.steadyMinutes } ?? true }

    public var headline: String {
        guard let averageMinutes, week.count >= 3 else { return "Learning how you sleep" }
        let gap = goal - averageMinutes
        if gap >= 5 { return "Go to bed \(min(60, (gap + 4) / 5 * 5)) minutes earlier this week" }
        return isSteady ? "Your sleep is on track" : "Keep a steadier bedtime this week"
    }

    public static func make(_ days: [DailyMetrics], goal: Int, today: LocalDay, calendar: Calendar = .current) -> SleepSummary {
        let from = today.adding(days: -13, calendar: calendar)
        let nights: [Night] = days.filter { $0.date >= from && $0.date <= today }.sorted { $0.date < $1.date }.compactMap { d in
            guard let minutes = d.sleepMinutes, minutes > 0 else { return nil }
            let noon = calendar.date(byAdding: .hour, value: -12, to: calendar.startOfDay(for: d.date.date(calendar: calendar)))
            func afterNoon(_ date: Date?) -> Double? {
                guard let date, let noon else { return nil }
                return date.timeIntervalSince(noon) / 60
            }
            return Night(day: d.date, minutes: minutes, asleep: afterNoon(d.sleepStart), awake: afterNoon(d.sleepEnd),
                         metGoal: minutes >= goal)
        }
        let weekFrom = today.adding(days: -6, calendar: calendar)
        let week = nights.filter { $0.day >= weekFrom }
        let bedtimes = week.compactMap(\.asleep)
        return SleepSummary(
            goal: goal, nights: nights, week: week,
            averageMinutes: week.isEmpty ? nil : Int((Double(week.map(\.minutes).reduce(0, +)) / Double(week.count)).rounded()),
            shortfallMinutes: week.map { max(0, goal - $0.minutes) }.reduce(0, +),
            bedtimeSpread: bedtimes.count >= 3 ? Int((bedtimes.max()! - bedtimes.min()!).rounded()) : nil)
    }
}

/// One night from Health.
public struct SleepNight: Equatable, Sendable {
    public var minutes: Double
    public var start: Date
    public var end: Date
}

public extension FitnessMath {
    /// Asleep intervals in order, with overlaps joined, as when the Watch
    /// and iPhone both record.
    static func merged(_ intervals: [(Date, Date)]) -> [(Date, Date)] {
        var merged: [(Date, Date)] = []
        for interval in intervals.filter({ $0.1 > $0.0 }).sorted(by: { $0.0 < $1.0 }) {
            if let last = merged.last, interval.0 <= last.1 {
                merged[merged.count - 1].1 = max(last.1, interval.1)
            } else {
                merged.append(interval)
            }
        }
        return merged
    }

    /// The day a stretch of sleep belongs to: the morning after. Sleep that
    /// ends after 6 in the evening is the start of the next night.
    static func sleepDay(endingAt end: Date, calendar: Calendar = .current) -> LocalDay {
        LocalDay(calendar.date(byAdding: .hour, value: 6, to: end) ?? end, calendar: calendar)
    }

    /// Each night's minutes asleep, naps included, and when its longest
    /// stretch began and ended (waking for under 90 minutes doesn't end it).
    static func sleepNights(_ intervals: [(Date, Date)], calendar: Calendar = .current) -> [LocalDay: SleepNight] {
        let byDay = Dictionary(grouping: merged(intervals)) { sleepDay(endingAt: $0.1, calendar: calendar) }
        return byDay.compactMapValues { parts in
            var stretches: [(Date, Date)] = []
            for part in parts {
                if let last = stretches.last, part.0.timeIntervalSince(last.1) < 90 * 60 {
                    stretches[stretches.count - 1].1 = part.1
                } else {
                    stretches.append(part)
                }
            }
            guard let main = stretches.max(by: { $0.1.timeIntervalSince($0.0) < $1.1.timeIntervalSince($1.0) }) else { return nil }
            return SleepNight(minutes: parts.map { $0.1.timeIntervalSince($0.0) / 60 }.reduce(0, +), start: main.0, end: main.1)
        }
    }

    /// Samples taken while asleep, averaged for each night. Awake readings
    /// swing with coffee, stairs and stress, so they are left out.
    static func whileAsleep(_ samples: [(Date, Double)], sleep intervals: [(Date, Date)],
                            calendar: Calendar = .current) -> [LocalDay: Double] {
        let asleep = merged(intervals)
        var byDay: [LocalDay: [Double]] = [:]
        var i = 0
        for sample in samples.sorted(by: { $0.0 < $1.0 }) {
            while i < asleep.count, asleep[i].1 < sample.0 { i += 1 }
            guard i < asleep.count else { break }
            if sample.0 >= asleep[i].0 {
                byDay[sleepDay(endingAt: asleep[i].1, calendar: calendar), default: []].append(sample.1)
            }
        }
        return byDay.mapValues { $0.reduce(0, +) / Double($0.count) }
    }
}
