import Foundation

/// How the athlete says they feel this morning. Optional, and it never
/// leaves the phone.
public enum BodyFeel: String, Codable, CaseIterable, Sendable {
    case fresh, normal, wornOut

    public var label: String {
        switch self {
        case .fresh: "Fresh"
        case .normal: "Normal"
        case .wornOut: "Worn out"
        }
    }
}

/// This morning's body signs, each against the athlete's own normal range
/// over the last 60 days. No score: a sign is normal or it isn't, and two or
/// more that aren't make a day to take easier.
public struct Recovery: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case hrv, restingHeartRate, sleep, feel }

    public enum State: Equatable, Sendable {
        case normal, off
        /// Not enough nights yet for a range; how many there are.
        case learning(nights: Int)
        /// No reading for today.
        case missing
    }

    public struct Sign: Equatable, Identifiable, Sendable {
        public var kind: Kind
        public var state: State
        /// Today's value: milliseconds, beats a minute or minutes asleep.
        public var value: Double?
        /// The normal range. `high` is nil when more is never a problem yet.
        public var low: Double?
        public var high: Double?
        public var id: Kind { kind }

        public init(kind: Kind, state: State, value: Double? = nil, low: Double? = nil, high: Double? = nil) {
            self.kind = kind
            self.state = state
            self.value = value
            self.low = low
            self.high = high
        }
    }

    public var date: LocalDay
    public var signs: [Sign]
    public var feel: BodyFeel?

    public init(date: LocalDay, signs: [Sign], feel: BodyFeel? = nil) {
        self.date = date
        self.signs = signs
        self.feel = feel
    }

    /// Signs that say something today, normal or off.
    public var judged: [Sign] { signs.filter { $0.state == .normal || $0.state == .off } }
    public var off: [Sign] { signs.filter { $0.state == .off } }

    /// Enough signs for an answer.
    public var isKnown: Bool { judged.count >= FitnessMath.signsOffForLow }
    /// Two or more signs are off: an easier day makes sense.
    public var isLow: Bool { off.count >= FitnessMath.signsOffForLow }

    private var learningNights: Int? {
        signs.compactMap { if case .learning(let n) = $0.state { n } else { nil } }.max()
    }

    public var headline: String { headline(restDay: false) }

    /// On a rest day there is nothing to train.
    public func headline(restDay: Bool) -> String {
        if isLow { return "Not fully recovered" }
        if isKnown { return (off.isEmpty ? "Recovered" : "Mostly recovered") + (restDay ? "" : ". Train as planned.") }
        return learningNights == nil ? "No reading from last night" : "Learning what's normal for you"
    }

    public var countLine: String {
        if isKnown {
            let normal = judged.count - off.count
            return "\(normal) of \(judged.count) body signs \(normal == 1 ? "is" : "are") normal for you"
        }
        if let nights = learningNights {
            return "\(nights) of \(FitnessMath.baselineMinNights) nights so far"
        }
        return "Wear your Watch to sleep to see how you recover"
    }

    /// "You slept 5 hours 20 minutes and your resting heart rate is up."
    public var reason: String? {
        let parts: [String] = off.compactMap { sign in
            switch sign.kind {
            case .hrv: "your recovery signal is lower than usual"
            case .restingHeartRate: "your resting heart rate is up"
            case .sleep: sign.value.map { "you slept \(TimeWords.words(minutes: Int($0)))" }
            case .feel: "you feel worn out"
            }
        }
        guard let last = parts.last else { return nil }
        let text = parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }
}

/// "7 hours 40 minutes", "50 minutes".
public enum TimeWords {
    public static func words(minutes: Int) -> String {
        let (h, m) = (minutes / 60, minutes % 60)
        if h == 0 { return counted(m, "minute") }
        return m == 0 ? counted(h, "hour") : "\(counted(h, "hour")) \(counted(m, "minute"))"
    }
}

public extension FitnessMath {
    // The server's recovery rule (engine feedback.py, FeedbackConfig).
    // Change both together.
    static let baselineDays = 60
    static let baselineMinNights = 14
    static let signsOffForLow = 2
    /// A night under this much sleep is off whatever is usual.
    static let shortSleepMinutes = 360
    private static let trendDays = 7
    private static let trendMinNights = 3
    private static let trendSD = 0.5
    private static let hrvMinSDLog = 0.05
    private static let restingMinSD = 2.0
    private static let sleepMinSD = 60.0

    /// Today's signs. Nil when Health has nothing at all to go on.
    static func recovery(_ days: [DailyMetrics], today: LocalDay, feel: BodyFeel? = nil,
                         calendar: Calendar = .current) -> Recovery? {
        let start = today.adding(days: -baselineDays, calendar: calendar)
        let before = days.filter { $0.date >= start && $0.date < today }
        let now = days.first { $0.date == today }
        let all = before + (now.map { [$0] } ?? [])
        guard all.contains(where: { $0.hrvMs != nil || $0.restingHr != nil || $0.sleepMinutes != nil }) else { return nil }

        var signs: [Recovery.Sign] = []

        // HRV is skewed, so its range is worked out on the log scale. It also
        // jumps about from night to night, so the week's average counts too.
        let hrvs = before.compactMap { $0.hrvMs }.map { Foundation.log($0) }
        if let base = range(hrvs, minSD: hrvMinSDLog) {
            let low = exp(base.mean - base.sd), high = exp(base.mean + base.sd)
            var sign = Recovery.Sign(kind: .hrv, state: .missing, value: now?.hrvMs, low: low, high: high)
            if let value = now?.hrvMs {
                let from = today.adding(days: -trendDays, calendar: calendar)
                let week = all.filter { $0.date > from }.compactMap { $0.hrvMs }.map { Foundation.log($0) }
                let trendLow = week.count >= trendMinNights && average(week) < base.mean - trendSD * base.sd
                sign.state = Foundation.log(value) < base.mean - base.sd || trendLow ? .off : .normal
            }
            signs.append(sign)
        } else {
            signs.append(Recovery.Sign(kind: .hrv, state: hrvs.isEmpty && now?.hrvMs == nil ? .missing : .learning(nights: hrvs.count),
                                       value: now?.hrvMs))
        }

        let resting = before.compactMap { $0.restingHr }.map(Double.init)
        let restingNow = now?.restingHr.map(Double.init)
        if let base = range(resting, minSD: restingMinSD) {
            let state: Recovery.State = restingNow.map { $0 > base.mean + base.sd ? .off : .normal } ?? .missing
            signs.append(Recovery.Sign(kind: .restingHeartRate, state: state, value: restingNow,
                                       low: base.mean - base.sd, high: base.mean + base.sd))
        } else {
            signs.append(Recovery.Sign(kind: .restingHeartRate,
                                       state: resting.isEmpty && restingNow == nil ? .missing : .learning(nights: resting.count),
                                       value: restingNow))
        }

        // A short night is off from the first one; against the usual once known.
        let base = range(before.compactMap { $0.sleepMinutes }.filter { $0 > 0 }.map(Double.init), minSD: sleepMinSD)
        let floor = max(Double(shortSleepMinutes), base.map { $0.mean - $0.sd } ?? 0)
        let slept = now?.sleepMinutes.map(Double.init)
        signs.append(Recovery.Sign(kind: .sleep, state: slept.map { $0 < floor ? .off : .normal } ?? .missing, value: slept,
                                   low: floor, high: base.map { max($0.mean + $0.sd, floor) }))

        if let feel {
            signs.append(Recovery.Sign(kind: .feel, state: feel == .wornOut ? .off : .normal))
        }
        return Recovery(date: today, signs: signs, feel: feel)
    }

    private static func average(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }

    /// Mean and spread, once there are enough nights.
    private static func range(_ values: [Double], minSD: Double) -> (mean: Double, sd: Double)? {
        guard values.count >= baselineMinNights else { return nil }
        let mean = average(values)
        let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count - 1)
        return (mean, max(variance.squareRoot(), minSD))
    }
}
