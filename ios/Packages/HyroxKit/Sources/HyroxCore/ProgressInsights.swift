import Foundation

/// What the Progress tab says in plain words (B + C revamp, Prakhar
/// 2026-12-06): a verdict per pillar, this week in three lines, and a
/// caption for each chart. Worked out from the plan, the log, the summary
/// and Apple Health, so it is testable without the UI.
public struct ProgressInsights: Equatable, Sendable {
    public enum Tone: String, Equatable, Sendable { case good, watch, info }

    /// One of the three readiness pillars: Showing up, Engine, Stations.
    public struct Pillar: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var verdict: String
        public var tone: Tone
        /// 0 to 1, how full its bar is.
        public var fraction: Double
    }

    /// A line of "This week in three lines": Working, Watch or Next.
    public struct Line: Equatable, Sendable, Identifiable {
        public enum Kind: String, Equatable, Sendable { case working, watch, next }
        public var kind: Kind
        public var text: String
        public var id: String { kind.rawValue }
        public var title: String {
            switch kind {
            case .working: "Working"
            case .watch: "Watch"
            case .next: "Next"
            }
        }
    }

    /// Share of run heart-rate time in zones 1 and 2, one week.
    public struct EasyWeek: Equatable, Sendable, Identifiable {
        public var weekStart: Date
        public var share: Double
        public var minutes: Double
        public var id: Date { weekStart }
    }

    /// Sessions done in the last 12 weeks that worked a station.
    public struct Practice: Equatable, Sendable, Identifiable {
        public var index: Int
        public var name: String
        public var sessions: Int
        /// The first planned session from today that works it.
        public var firstPlanned: LocalDay?
        /// That session's plan week.
        public var firstPlannedWeek: Int?
        public var id: Int { index }
    }

    /// One plan week on the streak card.
    public struct WeekBar: Equatable, Sendable, Identifiable {
        public var number: Int
        public var start: LocalDay
        public var done: Int
        public var planned: Int
        public var isCurrent: Bool
        public var isFuture: Bool
        public var id: Int { number }
        public var fraction: Double { planned > 0 ? min(1, Double(done) / Double(planned)) : 0 }
        public var onPlan: Bool { ProgressSummary.onPlan(done: done, planned: planned) }
    }

    public var headline: String
    public var headlineDetail: String
    public var pillars: [Pillar]
    public var lines: [Line]

    public var easyWeeks: [EasyWeek]
    public var easyCaption: String
    public var easyTone: Tone
    /// Top of zone 2, for "keep it under N bpm".
    public var easyCapBPM: Int

    public var restingHR: [FitnessSnapshot.Point]
    public var fitnessVerdict: String?
    public var fitnessCaption: String
    public var fitnessTone: Tone
    /// "HRV 40 ms, normal for you" and "VO2 max 41.2", only when there is data.
    public var extraSignals: [String]

    public var practice: [Practice]
    public var practiceCaption: String

    public var bars: [WeekBar]
    public var streakTitle: String
    public var streakCaption: String
    public var streakBadgeEarned: Bool

    /// The 5 km time the plan uses, if any.
    public var fiveKmSeconds: Int?
}

// MARK: - Building

public extension ProgressInsights {
    /// Easy share at or above this is "in the target zone" (75-85% easy).
    static let easyTarget = 0.75
    /// Below this, runs are "too hard".
    static let easyWatch = 0.6
    /// Run minutes with heart rate a week needs before we judge it.
    static let easyMinMinutes = 10.0
    static let streakGoal = 4

    static func make(summary: ProgressSummary, plan: PlanTree?, logs: [WorkoutLog], fitness: FitnessSnapshot?,
                     today: LocalDay = .today, calendar: Calendar = .current) -> ProgressInsights {
        let counted = logs.filter { $0.status != .skipped }
        let sessions = plan?.weeks.flatMap(\.sessions).filter { $0.status != .removed } ?? []
        let loggedIds = Set(counted.compactMap(\.sessionId))

        // Easy running, from run heart rate (all workouts if the phone has no run split yet).
        let zoneWeeks = fitness?.runZones ?? fitness?.zones ?? []
        let easyWeeks: [EasyWeek] = zoneWeeks.compactMap { w in
            let total = w.minutes.reduce(0, +)
            guard total > 0 else { return nil }
            return EasyWeek(weekStart: w.weekStart, share: w.minutes.prefix(2).reduce(0, +) / total, minutes: total)
        }
        let maxHR = fitness?.maxHeartRate ?? 190
        let cap = Int((Double(maxHR) * 0.7).rounded(.down))
        let latestEasy = easyWeeks.last { $0.minutes >= easyMinMinutes }
        let (easyCaption, easyTone) = easyWords(latestEasy, hasFitness: fitness != nil)

        // Resting heart rate against your own baseline.
        let rhr = fitness?.restingHeartRate ?? []
        let (fitnessVerdict, fitnessCaption, fitnessTone, rhrDelta) = restingWords(rhr)
        var extras: [String] = []
        if let hrv = fitness?.hrv, let last = hrv.last {
            let avg = hrv.map(\.value).reduce(0, +) / Double(hrv.count)
            let words = hrv.count < 3 ? "" : last.value < avg * 0.85 ? ", lower than usual" : last.value > avg * 1.15 ? ", higher than usual" : ", normal for you"
            extras.append("Heart rate variability \(Int(last.value.rounded())) ms\(words)")
        }
        if let vo2 = fitness?.vo2Max.last {
            extras.append(String(format: "Cardio fitness (VO₂ max) %.1f", vo2.value))
        }
        if let fitness, let pace = fitness.paceAtReferenceHR.last {
            extras.append("Pace at a heart rate of \(fitness.referenceHeartRate): \(Pace.format(Int(pace.value.rounded()))) per km")
        }

        // Station practice.
        let practice = stationPractice(plan: plan, logs: counted, today: today, calendar: calendar)
        let practised = practice.filter { $0.sessions > 0 }

        // Weekly bars and the streak.
        let bars = weekBars(plan: plan, logs: counted, today: today, calendar: calendar)
        let current = bars.first(where: \.isCurrent)
        let streak = summary.streakWeeks
        let (streakTitle, streakCaption) = streakWords(streak: streak, current: current)

        // This week so far: sessions planned before today (today's can still
        // happen) against done.
        let plannedSoFar = current.map { c in
            sessions.filter { $0.kind != .rest && $0.scheduledOn >= c.start && $0.scheduledOn < today }.count
        } ?? 0
        let doneThisWeek = summary.thisWeekDone

        // Pillars.
        var pillars: [Pillar] = []
        pillars.append(showingUp(bars: bars, plannedSoFar: plannedSoFar, doneThisWeek: doneThisWeek))
        pillars.append(engine(latestEasy, hasFitness: fitness != nil))
        if summary.hasStationData {
            pillars.append(Pillar(id: "stations", title: "Stations",
                                  verdict: "\(summary.stationsOnPace) of 8 on goal pace",
                                  tone: summary.stationsOnPace == 8 ? .good : .info,
                                  fraction: Double(summary.stationsOnPace) / 8))
        } else {
            pillars.append(Pillar(id: "stations", title: "Stations", verdict: "\(practised.count) of 8 practised",
                                  tone: practised.count == 8 ? .good : .info, fraction: Double(practised.count) / 8))
        }

        // Three lines.
        var lines: [Line] = []
        if summary.thisWeekPlanned > 0, doneThisWeek >= plannedSoFar, doneThisWeek > 0 {
            lines.append(Line(kind: .working, text: "\(doneThisWeek) of \(summary.thisWeekPlanned) sessions done, on schedule."))
        } else if let e = latestEasy, e.share >= easyTarget {
            lines.append(Line(kind: .working, text: "Your runs are mostly easy (\(percent(e.share))). Just right."))
        } else if let d = rhrDelta, d <= -2 {
            lines.append(Line(kind: .working, text: "Resting heart rate is down \(Int(-d)) beats a minute. Your engine is growing."))
        } else if streak >= 2 {
            lines.append(Line(kind: .working, text: "\(streak)-week streak. Keep it rolling."))
        } else if doneThisWeek > 0 {
            lines.append(Line(kind: .working, text: summary.thisWeekPlanned > 0
                ? "\(doneThisWeek) of \(summary.thisWeekPlanned) sessions done this week." : "\(doneThisWeek) sessions done this week."))
        }
        if let d = rhrDelta, d >= 5 {
            lines.append(Line(kind: .watch, text: "Resting heart rate is up \(Int(d)) beats a minute. Sleep well and keep today easy."))
        } else if let e = latestEasy, e.share < easyWatch {
            lines.append(Line(kind: .watch, text: "Your runs are too hard. Only \(percent(e.share)) was easy."))
        } else if summary.thisWeekPlanned > 0, plannedSoFar - doneThisWeek >= 2 {
            lines.append(Line(kind: .watch, text: "\(plannedSoFar - doneThisWeek) sessions behind this week. Fit one in, but don't double up."))
        }
        let next = sessions.filter { $0.kind != .rest && $0.status == .planned && $0.scheduledOn >= today && !loggedIds.contains($0.id) }
            .min { $0.scheduledOn < $1.scheduledOn }
        if let next {
            let when = next.scheduledOn == today ? "Today's" : next.scheduledOn == today.adding(days: 1, calendar: calendar)
                ? "Tomorrow's" : "\(next.scheduledOn.weekdayLong(calendar: calendar))'s"
            var text = "\(when) \(next.title.lowercasedFirst)"
            if next.kind == .run, let e = latestEasy, e.share < easyTarget { text += ", heart rate under \(cap)" }
            lines.append(Line(kind: .next, text: text + "."))
        } else if plan != nil {
            lines.append(Line(kind: .next, text: "Nothing left in this plan. Time to pick your next goal."))
        } else {
            lines.append(Line(kind: .next, text: "Make a plan of your own and this fills in."))
        }

        // Headline from the phase.
        let phase = summary.planWeek.flatMap { plan?.phase(ofWeek: $0) }
        let headline: String = switch phase?.type ?? "" {
        case "build": "Building strength"
        case "peak": "Sharpening for race day"
        case "taper": "Tapering, stay fresh"
        default: plan == nil ? "Your progress, at a glance" : "Building your base"
        }
        let watchCount = pillars.filter { $0.tone == .watch }.count
        let detail: String = {
            guard let n = summary.planWeek else { return "Train with a plan and this tracks it." }
            if watchCount == 0 { return "Right where week \(n) should be." }
            return watchCount == 1 ? "On course, with one thing to fix." : "A couple of things to fix this week."
        }()

        return ProgressInsights(
            headline: headline, headlineDetail: detail, pillars: pillars, lines: lines,
            easyWeeks: Array(easyWeeks.suffix(12)), easyCaption: easyCaption, easyTone: easyTone, easyCapBPM: cap,
            restingHR: Array(rhr.suffix(12)), fitnessVerdict: fitnessVerdict, fitnessCaption: fitnessCaption,
            fitnessTone: fitnessTone, extraSignals: extras,
            practice: practice, practiceCaption: practiceWords(practice),
            bars: bars, streakTitle: streakTitle, streakCaption: streakCaption,
            streakBadgeEarned: streak >= streakGoal,
            fiveKmSeconds: plan?.benchmarks?.fiveKmS
        )
    }

    // MARK: Pieces

    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    static func easyWords(_ week: EasyWeek?, hasFitness: Bool) -> (String, Tone) {
        guard let week else {
            return (hasFitness ? "Run with your Apple Watch and this fills in." : "Connect Apple Health to see how easy your runs are.", .info)
        }
        if week.share >= easyTarget { return ("In the target zone. Keep easy days easy.", .good) }
        let gap = Int(((easyTarget + 0.05 - week.share) * 100).rounded())
        return ("Gap to close: about \(gap) points.", week.share < easyWatch ? .watch : .info)
    }

    /// Verdict, caption, tone and the change in bpm against your baseline
    /// (the average of all weeks but the last).
    static func restingWords(_ points: [FitnessSnapshot.Point]) -> (String?, String, Tone, Double?) {
        guard let last = points.last else {
            return (nil, "Wear your Apple Watch overnight and your resting heart rate shows up here.", .info, nil)
        }
        guard points.count >= 3 else {
            return ("\(Int(last.value.rounded())) beats a minute", "A few more weeks and this shows your trend. Lower is fitter.", .info, nil)
        }
        let base = points.dropLast().map(\.value).reduce(0, +) / Double(points.count - 1)
        let delta = (last.value - base).rounded()
        if delta >= 5 {
            return ("Up \(Int(delta)) beats a minute", "Higher than your usual. Could be tiredness, stress or a cold. Take an easy day.", .watch, delta)
        }
        if delta <= -2 {
            return ("Down \(Int(-delta)) beats a minute", "Lower than your usual. Your aerobic engine is growing.", .good, delta)
        }
        return ("Steady", "As your engine grows this should drift down a few beats a minute by race day.", .info, delta)
    }

    static func showingUp(bars: [WeekBar], plannedSoFar: Int, doneThisWeek: Int) -> Pillar {
        // The last four plan weeks, counting this week only up to today.
        let recent = bars.filter { !$0.isFuture }.suffix(4)
        var planned = 0, done = 0
        for bar in recent {
            planned += bar.isCurrent ? plannedSoFar : bar.planned
            done += bar.isCurrent ? doneThisWeek : bar.done
        }
        guard planned > 0 else {
            return Pillar(id: "showing", title: "Showing up", verdict: "Just starting", tone: .info,
                          fraction: doneThisWeek > 0 ? 0.2 : 0)
        }
        let share = min(1, Double(done) / Double(planned))
        let (verdict, tone): (String, Tone) = share >= 0.75 ? ("On track", .good)
            : planned - done == 1 ? ("1 session to catch up", .info)
            : share >= 0.5 ? ("Slipping", .watch) : ("Behind", .watch)
        return Pillar(id: "showing", title: "Showing up", verdict: verdict, tone: tone, fraction: share)
    }

    static func engine(_ week: EasyWeek?, hasFitness: Bool) -> Pillar {
        guard let week else {
            return Pillar(id: "engine", title: "Engine", verdict: hasFitness ? "Needs runs with your Watch" : "Connect Apple Health",
                          tone: .info, fraction: 0)
        }
        let fraction = min(1, week.share / (easyTarget + 0.05))
        if week.share >= easyTarget { return Pillar(id: "engine", title: "Engine", verdict: "Easy runs, just right", tone: .good, fraction: fraction) }
        if week.share < easyWatch { return Pillar(id: "engine", title: "Engine", verdict: "Too much hard work", tone: .watch, fraction: fraction) }
        return Pillar(id: "engine", title: "Engine", verdict: "Nearly easy enough", tone: .info, fraction: fraction)
    }

    static func streakWords(streak: Int, current: WeekBar?) -> (String, String) {
        let need = current.map { Int((Double($0.planned) * ProgressSummary.streakShare).rounded(.up)) } ?? 0
        if streak == 0 {
            guard let current, current.planned > 0 else {
                return ("No streak yet", "Follow a plan and every week you hit 3 out of 4 sessions builds your streak.")
            }
            let left = max(0, need - current.done)
            return ("Week \(current.number) in progress",
                    left == 0 ? "Streak started. \(streakGoal) weeks in a row earns the \(streakGoal)-week streak badge."
                              : "Finish \(need) of \(current.planned) sessions this week to start your streak. \(streakGoal) weeks in a row earns a badge.")
        }
        let title = "\(streak)-week streak"
        if streak >= streakGoal { return (title, "Badge earned. Keep it going.") }
        let left = streakGoal - streak
        return (title, "\(left) more \(left == 1 ? "week" : "weeks") on plan earns the \(streakGoal)-week streak badge.")
    }

    /// Up to six plan weeks ending with this one, then upcoming weeks so at
    /// least four show.
    static func weekBars(plan: PlanTree?, logs: [WorkoutLog], today: LocalDay, calendar: Calendar) -> [WeekBar] {
        guard let plan else { return [] }
        let weeks = plan.weeks.sorted { $0.number < $1.number }
        guard let currentIndex = weeks.lastIndex(where: { $0.startDate <= today }) else {
            return weeks.prefix(4).map { bar($0, logs: logs, today: today, calendar: calendar) }
        }
        let first = max(0, currentIndex - 5)
        let last = min(weeks.count - 1, max(currentIndex, first + 3))
        return weeks[first...last].map { bar($0, logs: logs, today: today, calendar: calendar) }
    }

    private static func bar(_ week: PlanWeek, logs: [WorkoutLog], today: LocalDay, calendar: Calendar) -> WeekBar {
        let end = week.startDate.adding(days: 7, calendar: calendar)
        let done = logs.filter { let d = LocalDay($0.completedAt, calendar: calendar); return d >= week.startDate && d < end }.count
        let planned = week.sessions.filter { $0.kind != .rest && $0.status != .removed }.count
        return WeekBar(number: week.number, start: week.startDate, done: done, planned: planned,
                       isCurrent: week.startDate <= today && today < end, isFuture: week.startDate > today)
    }

    /// Exercise ids of the eight stations, in race order (engine exercises.py).
    static let stationExerciseIds = ["skierg", "sled_push", "sled_pull", "burpee_broad_jump", "row",
                                     "farmers_carry", "sandbag_lunges", "wall_balls"]
    /// Phrases in a block label that mean the station itself, for blocks
    /// without an exercise id.
    static let stationPhrases: [[String]] = [
        ["skierg", "ski erg", "ski-erg"], ["sled push"], ["sled pull"], ["broad jump"],
        ["rowing", "row erg", "rower", "erg row"], ["farmer"], ["sandbag lunge", "walking lunge"], ["wall ball"],
    ]

    /// Stations a session works.
    static func stations(in session: PlannedSession) -> Set<Int> {
        var out: Set<Int> = []
        for block in session.blocks {
            if let id = block.exerciseId, let i = stationExerciseIds.firstIndex(of: id) { out.insert(i); continue }
            let label = block.label.lowercased()
            for (i, phrases) in stationPhrases.enumerated() where phrases.contains(where: { label.contains($0) }) { out.insert(i) }
            if label == "row" || label.hasPrefix("row ") { out.insert(4) }
        }
        return out
    }

    static func stationPractice(plan: PlanTree?, logs: [WorkoutLog], today: LocalDay, calendar: Calendar) -> [Practice] {
        let sessions = plan?.weeks.flatMap { w in w.sessions.map { (w.number, $0) } } ?? []
        let byId = Dictionary(sessions.map { ($0.1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let since = ProgressSummary.monday(of: today, calendar: calendar).adding(days: -7 * (ProgressSummary.calendarWeeks - 1), calendar: calendar)
        var counts = Array(repeating: 0, count: 8)
        var countedSessions: Set<UUID> = []
        for log in logs where LocalDay(log.completedAt, calendar: calendar) >= since {
            guard let id = log.sessionId, let entry = byId[id], countedSessions.insert(id).inserted else { continue }
            for i in stations(in: entry.1) { counts[i] += 1 }
        }
        let loggedIds = Set(logs.compactMap(\.sessionId))
        let upcoming = sessions.filter { $0.1.status == .planned && $0.1.scheduledOn >= today && !loggedIds.contains($0.1.id) }
            .sorted { $0.1.scheduledOn < $1.1.scheduledOn }
        return Stations.names.enumerated().map { i, name in
            let first = upcoming.first { stations(in: $0.1).contains(i) }
            return Practice(index: i, name: name, sessions: counts[i], firstPlanned: first?.1.scheduledOn, firstPlannedWeek: first?.0)
        }
    }

    static func practiceWords(_ practice: [Practice]) -> String {
        let done = practice.filter { $0.sessions > 0 }.map(\.name)
        let missing = practice.filter { $0.sessions == 0 }
        if missing.isEmpty { return "You've practised all eight stations. Now it's about getting faster." }
        let soonest = missing.filter { $0.firstPlannedWeek != nil }.sorted { ($0.firstPlanned!, $0.index) < ($1.firstPlanned!, $1.index) }
        var text = done.isEmpty ? "No station work logged yet." : "You've practised \(list(done))."
        if let first = soonest.first, let week = first.firstPlannedWeek {
            let sameWeek = soonest.filter { $0.firstPlannedWeek == week }.prefix(2).map(\.name)
            text += " \(list(sameWeek)) \(sameWeek.count == 1 ? "shows" : "show") up next, in week \(week)."
        } else if !done.isEmpty {
            text += " \(list(missing.prefix(2).map(\.name))) aren't in your plan yet."
        }
        return text
    }

    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        default: names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }
}

// MARK: - Sample (guests exploring the app)

public extension ProgressInsights {
    static func sample(_ summary: ProgressSummary) -> ProgressInsights {
        let calendar = Calendar.mondayFirst
        let monday = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let weeks = (0..<8).map { calendar.date(byAdding: .weekOfYear, value: $0 - 7, to: monday) ?? monday }
        let shares = [0.42, 0.48, 0.55, 0.61, 0.66, 0.72, 0.74, 0.79]
        let rhr = [62.0, 62, 61, 61, 60, 59, 59, 58]
        let counts = [6, 5, 4, 5, 6, 3, 4, 2]
        let practice = Stations.names.enumerated().map { i, n in Practice(index: i, name: n, sessions: counts[i], firstPlanned: nil, firstPlannedWeek: nil) }
        let current = summary.planWeek ?? 7
        let bars = (max(1, current - 5)...current).map { n in
            WeekBar(number: n, start: .today, done: n == current ? summary.thisWeekDone : 5, planned: 5, isCurrent: n == current, isFuture: false)
        }
        return ProgressInsights(
            headline: "Building strength", headlineDetail: "On course, with one thing to fix.",
            pillars: [
                Pillar(id: "showing", title: "Showing up", verdict: "On track", tone: .good, fraction: 0.9),
                Pillar(id: "engine", title: "Engine", verdict: "Easy runs, just right", tone: .good, fraction: 0.99),
                Pillar(id: "stations", title: "Stations", verdict: "\(summary.stationsOnPace) of 8 on goal pace", tone: .info,
                       fraction: Double(summary.stationsOnPace) / 8),
            ],
            lines: [
                Line(kind: .working, text: "Your runs are mostly easy (79%). Just right."),
                Line(kind: .watch, text: "Sled push is your biggest gap to goal pace."),
                Line(kind: .next, text: "Tomorrow's sled push intervals."),
            ],
            easyWeeks: zip(weeks, shares).map { EasyWeek(weekStart: $0, share: $1, minutes: 120) },
            easyCaption: "In the target zone. Keep easy days easy.", easyTone: .good, easyCapBPM: 133,
            restingHR: zip(weeks, rhr).map { FitnessSnapshot.Point(date: $0, value: $1) },
            fitnessVerdict: "Down 3 beats a minute", fitnessCaption: "Lower than your usual. Your aerobic engine is growing.",
            fitnessTone: .good, extraSignals: ["Heart rate variability 58 ms, normal for you", "Cardio fitness (VO₂ max) 46.5"],
            practice: practice, practiceCaption: "You've practised all eight stations. Now it's about getting faster.",
            bars: bars, streakTitle: "6-week streak", streakCaption: "Badge earned. Keep it going.", streakBadgeEarned: true,
            fiveKmSeconds: 1500
        )
    }
}

extension String {
    /// "Run/walk intervals" -> "run/walk intervals", leaving "SkiErg" alone.
    var lowercasedFirst: String {
        guard let first, first.isUppercase, dropFirst().first?.isUppercase != true else { return self }
        return first.lowercased() + dropFirst()
    }
}
