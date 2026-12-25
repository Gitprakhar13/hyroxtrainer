import Foundation

/// One short, encouraging line for a day of the plan. Written by rules for
/// now: the session type, where the week and plan stand, and race day.
public enum Motivation {
    public struct Context: Equatable, Sendable {
        public var kind: TrainingKind
        public var isKey: Bool
        public var isToday: Bool
        public var isPast: Bool
        public var isDone: Bool
        /// Logged as part of the session.
        public var isPartial: Bool
        public var doneThisWeek: Int
        public var dueThisWeek: Int
        public var weekNumber: Int
        public var totalWeeks: Int
        public var isLighterWeek: Bool
        public var daysToRace: Int?
        /// Picks between phrasings so the same day reads the same each time.
        public var seed: Int

        public init(kind: TrainingKind, isKey: Bool = false, isToday: Bool, isPast: Bool, isDone: Bool, isPartial: Bool = false,
                    doneThisWeek: Int, dueThisWeek: Int, weekNumber: Int, totalWeeks: Int,
                    isLighterWeek: Bool = false, daysToRace: Int? = nil, seed: Int = 0) {
            self.kind = kind
            self.isKey = isKey
            self.isToday = isToday
            self.isPast = isPast
            self.isDone = isDone
            self.isPartial = isPartial
            self.doneThisWeek = doneThisWeek
            self.dueThisWeek = dueThisWeek
            self.weekNumber = weekNumber
            self.totalWeeks = totalWeeks
            self.isLighterWeek = isLighterWeek
            self.daysToRace = daysToRace
            self.seed = seed
        }
    }

    public static func line(_ c: Context) -> String {
        if c.isDone {
            if c.dueThisWeek > 0 && c.doneThisWeek >= c.dueThisWeek {
                return "Every session this week is done. That's how race fitness is built."
            }
            return pick(c, [
                "Done and banked. \(c.doneThisWeek) of \(c.dueThisWeek) this week.",
                "That one counts. Consistency beats any single big day.",
            ])
        }
        if c.isPartial { return "You did part of it, and that still helps. Pick it up again next session." }
        if c.isPast {
            return c.kind == .rest
                ? "Rest taken. Your legs thank you."
                : "Missed it? No stress. One session never makes or breaks a plan. Log it if you did it."
        }
        if let days = c.daysToRace, days >= 0, days <= 7, c.isToday {
            return days == 0 ? "Race day. You've done the work. Go enjoy it."
                : "\(days) day\(days == 1 ? "" : "s") to go. Stay sharp, stay fresh, trust the training."
        }
        if c.kind == .rest {
            return pick(c, [
                "Rest is training too. This is when your body adapts.",
                "Recharge today. Sleep, eat well, and come back stronger.",
            ])
        }
        if c.isLighterWeek {
            return "A lighter week on purpose. Easy days now mean bigger gains next week."
        }
        let late = c.totalWeeks > 0 && Double(c.weekNumber) / Double(c.totalWeeks) > 0.75
        var lines: [String]
        switch c.kind {
        case .run:
            lines = c.isKey
                ? ["The run is half the race. Hit your paces and the stations get easier.",
                   "A key run today. Steady, controlled, and finish strong."]
                : ["Easy miles build the engine. Keep it conversational.",
                   "Relaxed pace today. Your aerobic base is doing quiet work."]
        case .strength:
            lines = ["Strong legs push sleds. Lift with intent.",
                     "Strength today pays off on every station on race day."]
        case .stations:
            lines = late
                ? ["Race-like work now. Practise the pace you'll hold on the day.",
                   "This is where Hyrox is won: moving well when you're tired."]
                : ["Station practice: smooth reps first, then speed.",
                   "Own the movements now and they'll feel easy on race day."]
        case .recovery:
            lines = ["Easy movement to help your body recover. Keep it light.",
                     "Recovery day. Move gently and let the hard work sink in."]
        case .rest:
            lines = ["Rest is training too."]
        }
        if c.isToday, c.dueThisWeek > 0, c.doneThisWeek > 0 {
            lines = lines.map { "\($0) \(c.doneThisWeek) of \(c.dueThisWeek) done this week." }
        }
        return pick(c, lines)
    }

    private static func pick(_ c: Context, _ lines: [String]) -> String {
        lines[abs(c.seed) % lines.count]
    }
}
