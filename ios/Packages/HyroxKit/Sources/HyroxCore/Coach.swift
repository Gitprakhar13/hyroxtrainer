import Foundation

// The coach loop (feedback-loop contract, 2026-11-28): the phone uploads a
// daily health summary after consent, the server keeps an athlete state and
// suggests plan changes, and the athlete accepts or declines each one.

/// How ready the body looks today, from HRV and resting heart rate against
/// the athlete's own baseline.
public struct Readiness: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case green, amber, red }

    public var date: LocalDay
    public var status: Status
    /// Today's HRV against the 28-day baseline, in percent.
    public var hrvVsBaselinePct: Double?
    /// Today's resting heart rate against the 28-day baseline, in bpm.
    public var restingHrVsBaselineBpm: Double?

    public init(date: LocalDay, status: Status, hrvVsBaselinePct: Double? = nil, restingHrVsBaselineBpm: Double? = nil) {
        self.date = date
        self.status = status
        self.hrvVsBaselinePct = hrvVsBaselinePct
        self.restingHrVsBaselineBpm = restingHrVsBaselineBpm
    }

    /// One line for the Today card.
    public var line: String {
        switch status {
        case .green: "Recovered. Train as planned."
        case .amber: "A little under-recovered. Ease off a notch today."
        case .red: "Your body is under strain. Go easy or rest today."
        }
    }

    public var detail: String? {
        var parts: [String] = []
        if let hrv = hrvVsBaselinePct {
            let pct = Int(hrv.rounded())
            parts.append(pct == 0 ? "heart rate variability normal for you"
                         : "heart rate variability \(abs(pct))% \(pct > 0 ? "above" : "below") your normal")
        }
        if let rhr = restingHrVsBaselineBpm {
            let beats = Int(rhr.rounded())
            parts.append(beats == 0 ? "resting heart rate normal"
                         : "resting heart rate \(beats > 0 ? "up" : "down") \(abs(beats)) beat\(abs(beats) == 1 ? "" : "s") a minute")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// A change the coach suggests. Nothing changes until the athlete accepts.
public struct Suggestion: Codable, Equatable, Identifiable, Sendable {
    // The server can add values (the AI coach writes "goal" suggestions), so
    // an unknown one decodes to a safe default instead of failing Today.
    public enum Group: String, Codable, Sendable {
        case safety, goal, adherence, progress
        public init(from decoder: Decoder) throws {
            self = Group(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .progress
        }
    }
    public enum Scope: String, Codable, Sendable {
        case today, week, program
        public init(from decoder: Decoder) throws {
            self = Scope(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .week
        }
    }
    public enum Status: String, Codable, Sendable {
        case pending, applying, accepted, declined, expired
        public init(from decoder: Decoder) throws {
            self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .expired
        }
    }

    public struct Affects: Codable, Equatable, Sendable {
        public var from: LocalDay
        public var to: LocalDay?
        public var sessions: Int
        public init(from: LocalDay, to: LocalDay? = nil, sessions: Int) {
            self.from = from
            self.to = to
            self.sessions = sessions
        }
    }

    public var id: UUID
    public var planId: UUID?
    public var ruleId: String
    public var group: Group
    public var scope: Scope
    public var title: String
    public var reason: String
    public var affects: Affects?
    public var status: Status
    public var createdAt: Date
    public var expiresAt: Date?

    public init(id: UUID = UUID(), planId: UUID? = nil, ruleId: String, group: Group, scope: Scope, title: String,
                reason: String, affects: Affects? = nil, status: Status = .pending, createdAt: Date = .now, expiresAt: Date? = nil) {
        self.id = id
        self.planId = planId
        self.ruleId = ruleId
        self.group = group
        self.scope = scope
        self.title = title
        self.reason = reason
        self.affects = affects
        self.status = status
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }

    /// "Changes 3 sessions from Mon 1 Dec", for the card.
    public var affectsLine: String? {
        guard let affects else { return nil }
        let from = affects.from.date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let count = affects.sessions == 1 ? "1 session" : "\(affects.sessions) sessions"
        switch scope {
        case .today: return "Changes today's session"
        case .week: return "Changes \(count) this week"
        // A rebuild replaces every session from that day on; the server
        // doesn't count them, so don't show "0 sessions".
        case .program: return affects.sessions > 0 ? "Rebuilds \(count) from \(from)" : "Rebuilds your plan from \(from)"
        }
    }
}

public struct SuggestionList: Decodable, Equatable, Sendable {
    public var suggestions: [Suggestion]
}

public struct SuggestionAccepted: Decodable, Equatable, Sendable {
    public var jobId: UUID
    public var suggestion: Suggestion
}

public struct SuggestionDeclined: Decodable, Equatable, Sendable {
    public var suggestion: Suggestion
}

/// One day of the health summary the phone uploads.
public struct DailyMetrics: Codable, Equatable, Sendable {
    public var date: LocalDay
    public var restingHr: Int?
    public var hrvMs: Double?
    public var sleepMinutes: Int?
    public var vo2max: Double?
    public var activeEnergyKcal: Int?
    public var sources: [String]

    public init(date: LocalDay, restingHr: Int? = nil, hrvMs: Double? = nil, sleepMinutes: Int? = nil,
                vo2max: Double? = nil, activeEnergyKcal: Int? = nil, sources: [String] = ["apple_health"]) {
        self.date = date
        self.restingHr = restingHr
        self.hrvMs = hrvMs
        self.sleepMinutes = sleepMinutes
        self.vo2max = vo2max
        self.activeEnergyKcal = activeEnergyKcal
        self.sources = sources
    }

    public var isEmpty: Bool {
        restingHr == nil && hrvMs == nil && sleepMinutes == nil && vo2max == nil && activeEnergyKcal == nil
    }
}

public struct DailyMetricsUpload: Encodable, Equatable, Sendable {
    public var days: [DailyMetrics]
    public init(days: [DailyMetrics]) { self.days = days }
}

public struct DailyMetricsStored: Decodable, Equatable, Sendable {
    public var stored: Int
    public var jobId: UUID?
}

/// The health data terms the athlete agrees to before the daily summary is
/// uploaded. Bump `version` whenever the text changes.
public enum CoachTerms {
    public static let scope = "health_sync"
    public static let version = "hs-2026-12-24"  // under 20 characters so older servers accept it

    public static let summary: [String] = [
        "Once a day, HyroxTrainer sends a short summary from Apple Health to its servers: resting heart rate, heart rate variability, sleep time, VO2 max and active energy.",
        "Your coach uses it, with your logged workouts, to judge recovery and training load and to suggest plan changes. Nothing changes without your OK.",
        "If you also use the AI coach, averages of it go to Google Gemini, without your name.",
        "It is never sold, never used for ads, and never shared except with the services that run the app.",
        "You can stop sharing any time in Profile. Stopping removes the summaries already sent.",
    ]

    public static let full = """
    Health Data Terms (version \(version))

    1. What is shared. With your permission, HyroxTrainer reads health data from Apple Health on your iPhone and sends a daily summary to its servers: resting heart rate, heart rate variability (HRV), time asleep, VO2 max and active energy, one value per day, plus which device recorded it. Your workout logs are sent separately when you log or finish a session. Raw heart rate samples and location are not sent.

    2. Why. The summary is used only to coach you: to estimate your recovery and training load, and to suggest changes to your training plan. Every change is a suggestion that you accept or decline. Nothing is changed automatically.

    3. Who sees it. Your data is stored with our hosting providers (Supabase and Google Cloud, in the United States) and is visible only to you and to the systems that run HyroxTrainer. If you have also agreed to the AI Terms, averages of these numbers, without your name, email or account, are sent to Google Gemini, an AI service, to write and review your plan. Without that agreement they are not. We do not sell it, use it for advertising, or share it with data brokers. Data from Apple Health is never used for marketing, as Apple requires.

    4. Your choices. Sharing is optional; the app works without it, with less personal coaching. You can stop at any time in Profile > Coach data sharing. When you stop, we stop collecting and delete the summaries already stored. Deleting your account deletes all of your data.

    5. Not medical advice. HyroxTrainer is a training app, not a medical device. Readiness and suggestions are general training guidance. If you feel unwell, have pain, or have a health condition, talk to a doctor before training.

    6. Changes. If these terms change, the app asks you to agree again before sharing continues.
    """
}

public extension FitnessMath {
    /// One value per local day: the mean, the sum, or the last sample.
    enum DailyReduce: Sendable { case mean, sum, last }

    static func daily(_ samples: [(Date, Double)], _ reduce: DailyReduce,
                      calendar: Calendar = .current) -> [LocalDay: Double] {
        let groups = Dictionary(grouping: samples.sorted { $0.0 < $1.0 }) { LocalDay($0.0, calendar: calendar) }
        return groups.mapValues { items in
            let values = items.map(\.1)
            switch reduce {
            case .mean: return values.reduce(0, +) / Double(values.count)
            case .sum: return values.reduce(0, +)
            case .last: return values.last ?? 0
            }
        }
    }

    /// Minutes asleep per night, counted on the day the sleep ends (so last
    /// night's sleep belongs to this morning). Overlapping intervals, as when
    /// the Watch and iPhone both record, are merged before adding up.
    static func sleepMinutes(_ intervals: [(Date, Date)], calendar: Calendar = .current) -> [LocalDay: Double] {
        let sorted = intervals.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
        var merged: [(Date, Date)] = []
        for interval in sorted {
            if let last = merged.last, interval.0 <= last.1 {
                merged[merged.count - 1].1 = max(last.1, interval.1)
            } else {
                merged.append(interval)
            }
        }
        var byDay: [LocalDay: Double] = [:]
        for (start, end) in merged {
            byDay[LocalDay(end, calendar: calendar), default: 0] += end.timeIntervalSince(start) / 60
        }
        return byDay
    }

    /// Builds the upload, oldest first, keeping only values in the ranges the
    /// server accepts and leaving out empty days.
    static func dailyMetrics(restingHR: [LocalDay: Double], hrv: [LocalDay: Double], sleep: [LocalDay: Double],
                             vo2Max: [LocalDay: Double], activeEnergy: [LocalDay: Double]) -> [DailyMetrics] {
        let days = Set(restingHR.keys).union(hrv.keys).union(sleep.keys).union(vo2Max.keys).union(activeEnergy.keys)
        func inRange(_ v: Double?, _ range: ClosedRange<Double>) -> Double? { v.flatMap { range.contains($0) ? $0 : nil } }
        return days.sorted().compactMap { day in
            let m = DailyMetrics(
                date: day,
                restingHr: inRange(restingHR[day], 30...120).map { Int($0.rounded()) },
                hrvMs: inRange(hrv[day], 5...300).map { ($0 * 10).rounded() / 10 },
                sleepMinutes: inRange(sleep[day], 0...1080).map { Int($0.rounded()) },
                vo2max: inRange(vo2Max[day], 10...90).map { ($0 * 10).rounded() / 10 },
                activeEnergyKcal: inRange(activeEnergy[day], 0...10000).map { Int($0.rounded()) })
            return m.isEmpty ? nil : m
        }
    }

    /// A night under this much sleep is a low-recovery day (the server's
    /// short_sleep_minutes).
    static let shortSleepMinutes = 360

    /// On-phone readiness when the server has none yet, using the server's
    /// rule: a day is low when HRV is down 15% or more, or resting HR is up
    /// 7 bpm or more, against the mean of the 7 days before it (at least 3),
    /// or when last night's sleep was under 6 hours.
    /// Amber when today is low, red when today and yesterday are both low.
    /// The coach review of these thresholds is still open.
    static func readiness(_ days: [DailyMetrics], today: LocalDay, calendar: Calendar = .current) -> Readiness? {
        guard let current = deltas(days, on: today, calendar: calendar) else { return nil }
        let status: Readiness.Status
        if !current.low {
            status = .green
        } else if deltas(days, on: today.adding(days: -1, calendar: calendar), calendar: calendar)?.low == true {
            status = .red
        } else {
            status = .amber
        }
        return Readiness(date: today, status: status, hrvVsBaselinePct: current.hrvPct, restingHrVsBaselineBpm: current.rhrDelta)
    }

    private static func deltas(_ days: [DailyMetrics], on day: LocalDay,
                               calendar: Calendar) -> (hrvPct: Double?, rhrDelta: Double?, low: Bool)? {
        guard let current = days.first(where: { $0.date == day }) else { return nil }
        let start = day.adding(days: -7, calendar: calendar)
        let baseline = days.filter { $0.date >= start && $0.date < day }
        let hrvBase = baseline.compactMap(\.hrvMs)
        let rhrBase = baseline.compactMap(\.restingHr).map(Double.init)
        let hrvPct: Double? = current.hrvMs.flatMap { hrv in
            hrvBase.count >= 3 ? (hrv / (hrvBase.reduce(0, +) / Double(hrvBase.count)) - 1) * 100 : nil
        }
        let rhrDelta: Double? = current.restingHr.flatMap { rhr in
            rhrBase.count >= 3 ? Double(rhr) - rhrBase.reduce(0, +) / Double(rhrBase.count) : nil
        }
        let shortSleep = current.sleepMinutes.map { $0 < shortSleepMinutes } ?? false
        guard hrvPct != nil || rhrDelta != nil || current.sleepMinutes != nil else { return nil }
        return (hrvPct, rhrDelta, (hrvPct ?? 0) <= -15 || (rhrDelta ?? 0) >= 7 || shortSleep)
    }
}
