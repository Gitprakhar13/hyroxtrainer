import Foundation

/// The one line above today's facts: what today's workout means for the
/// week, in plain words. Nil when there is nothing left to do today, because
/// the top of the screen already says so.
public enum TodayLine {
    public struct Context: Equatable, Sendable {
        /// Workouts logged this week, and all that were planned.
        public var done: Int
        public var planned: Int
        /// Today's workouts still to do.
        public var today: Int
        /// Weekdays earlier this week with a workout still open.
        public var missed: [String]
        /// Nothing was ever logged.
        public var isFirst: Bool
        /// Two or more body signs are off this morning.
        public var isLow: Bool
        public var daysToRace: Int?

        public init(done: Int, planned: Int, today: Int, missed: [String] = [], isFirst: Bool = false, isLow: Bool = false,
                    daysToRace: Int? = nil) {
            self.done = done
            self.planned = planned
            self.today = today
            self.missed = missed
            self.isFirst = isFirst
            self.isLow = isLow
            self.daysToRace = daysToRace
        }
    }

    public static func line(_ c: Context) -> String? {
        guard c.today > 0 else { return nil }
        if let days = c.daysToRace, (0...7).contains(days) {
            return days == 0 ? "Race day. Go enjoy it." : "\(counted(days, "day")) to your race. Stay fresh."
        }
        if c.isFirst { return "First workout. Start lighter than you think." }
        if c.isLow { return c.done > 0 ? "\(word(c.done).capitalized) done this week. Go by feel today." : "Go by feel today." }
        if let first = c.missed.first {
            return "Do today's first. \(c.missed.count == 1 ? "\(first)'s" : "The others") can wait."
        }
        if c.done == 0 { return "First workout of the week." }
        let after = c.done + c.today
        return "\(word(c.done).capitalized) done this week. Today \(after >= c.planned ? "finishes it" : "makes \(word(after))")."
    }

    private static func word(_ n: Int) -> String {
        let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return words.indices.contains(n) ? words[n] : "\(n)"
    }
}

public extension Recovery {
    /// One body sign on the shared bar of Today.
    struct Mark: Equatable, Identifiable, Sendable {
        public var id: Kind
        /// 0 to 1 along the bar. The normal range is `normalBand`.
        public var position: Double
        public var isOff: Bool
    }

    /// Where every sign's own normal range sits on the shared bar.
    static let normalBand = 0.2...0.8

    /// Each sign with a reading, placed against its own normal range. A
    /// normal sign is always inside the band and an off one always outside.
    var marks: [Mark] {
        let placed = judged.map { sign in
            let isOff = sign.state == .off
            let band = Self.normalBand
            var at = (band.lowerBound + band.upperBound) / 2
            if let value = sign.value, let low = sign.low {
                let high = max(sign.high ?? max(value, low * 1.4), low + 0.001)
                at = band.lowerBound + (value - low) / (high - low) * (band.upperBound - band.lowerBound)
            } else if isOff {
                at = 0
            }
            let inset = 0.06
            if isOff {
                // Short sleep is off even inside your usual range.
                at = at > band.upperBound ? min(max(at, band.upperBound + inset), 1 - inset / 2)
                    : max(min(at, band.lowerBound - inset), inset / 2)
            } else {
                at = min(max(at, band.lowerBound + inset), band.upperBound - inset)
            }
            return Mark(id: sign.kind, position: at, isOff: isOff)
        }
        let band = Self.normalBand, inset = 0.06
        return Self.spread(placed.filter { $0.position < band.lowerBound }, in: inset / 2...band.lowerBound - inset)
            + Self.spread(placed.filter { band.contains($0.position) }, in: band.lowerBound + inset...band.upperBound - inset)
            + Self.spread(placed.filter { $0.position > band.upperBound }, in: band.upperBound + inset...1 - inset / 2)
    }

    /// Moves dots that would cover each other apart, inside their part of the bar.
    private static func spread(_ marks: [Mark], in range: ClosedRange<Double>) -> [Mark] {
        guard marks.count > 1 else { return marks }
        let gap = min(0.08, (range.upperBound - range.lowerBound) / Double(marks.count - 1))
        var out = marks.sorted { $0.position < $1.position }
        for i in 1..<out.count { out[i].position = max(out[i].position, out[i - 1].position + gap) }
        // Pushed past the end: walk back from there.
        out[out.count - 1].position = min(out[out.count - 1].position, range.upperBound)
        for i in (0..<out.count - 1).reversed() { out[i].position = min(out[i].position, out[i + 1].position - gap) }
        return out
    }

    /// Nights read so far, while the normal range is still being learned.
    var nightsLearned: Int? {
        isKnown ? nil : signs.compactMap { if case .learning(let n) = $0.state { n } else { nil } }.max()
    }
}

public extension FitnessMath {
    /// How close a likely finish is to the goal: full at the goal, empty a
    /// quarter over it, so a few minutes gained can be seen.
    static func finishFraction(predicted: Int, goal: Int) -> Double {
        guard goal > 0 else { return 0 }
        return min(1, max(0, 1 - (Double(predicted) / Double(goal) - 1) / 0.25))
    }
}
