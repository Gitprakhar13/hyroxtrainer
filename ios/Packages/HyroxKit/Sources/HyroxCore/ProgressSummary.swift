import Foundation

/// Everything the Progress tab shows, worked out from the active plan and the
/// workout log: the 12-week calendar and streak, this week's sessions, the
/// eight stations against goal pace, goals and badges.
public struct ProgressSummary: Equatable, Sendable {
    /// What a calendar day shows.
    public enum Mark: String, Equatable, Sendable {
        case run, strength, stations, recovery, none, future
    }

    public struct Week: Equatable, Sendable, Identifiable {
        public var start: LocalDay
        /// Monday first, seven entries.
        public var days: [Mark]
        public var id: String { start.iso }
    }

    public struct Station: Equatable, Sendable, Identifiable {
        public var index: Int
        public var name: String
        public var predictedSeconds: Int?
        public var targetSeconds: Int?
        /// Predicted minus target. Positive means time to find.
        public var gapSeconds: Int?
        public var id: Int { index }

        public var onPace: Bool { (gapSeconds ?? 1) <= 0 }

        /// Target over predicted: 1 is goal pace, above 1 is faster than goal.
        public var score: Double? {
            guard let p = predictedSeconds, let t = targetSeconds, p > 0, t > 0 else { return nil }
            return Double(t) / Double(p)
        }
    }

    public struct Goal: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
        public var fraction: Double
        public var done: Bool
        public var kind: TrainingKind
    }

    public struct Badge: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var symbol: String
        public var earned: Bool
    }

    /// A planned block in the next two weeks that works the focus station.
    public struct Support: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var label: String
        public var day: LocalDay
    }

    public var weeks: [Week]
    public var sessionsLogged: Int
    public var streakWeeks: Int
    public var thisWeekDone: Int
    public var thisWeekPlanned: Int
    public var planWeek: Int?
    public var planWeeks: Int
    public var weeksToRace: Int?
    public var predictedSeconds: Int?
    public var goalSeconds: Int?
    public var stations: [Station]
    /// The station furthest behind goal pace, if any is behind.
    public var focus: Int?
    public var support: [Support]
    public var goals: [Goal]
    public var badges: [Badge]

    public var hasStationData: Bool { stations.contains { $0.score != nil } }
    public var stationsOnPace: Int { stations.filter { $0.score != nil && $0.onPace }.count }
}

// MARK: - Building from the plan and the log

public extension ProgressSummary {
    static let calendarWeeks = 12
    /// A week counts toward the streak when at least this share of its
    /// planned sessions is done.
    static let streakShare = 0.75

    static func make(plan: PlanTree?, logs: [WorkoutLog], today: LocalDay = .today,
                     calendar: Calendar = .current) -> ProgressSummary {
        let counted = logs.filter { $0.status != .skipped }
        var byDay: [LocalDay: [Mark]] = [:]
        for log in counted {
            byDay[LocalDay(log.completedAt, calendar: calendar), default: []].append(mark(forKind: log.kind))
        }
        func done(from start: LocalDay, days: Int = 7) -> Int {
            let end = start.adding(days: days, calendar: calendar)
            return counted.filter { let d = LocalDay($0.completedAt, calendar: calendar); return d >= start && d < end }.count
        }

        // Calendar: twelve Monday-first weeks ending with this one.
        let thisMonday = monday(of: today, calendar: calendar)
        let firstMonday = thisMonday.adding(days: -7 * (calendarWeeks - 1), calendar: calendar)
        let weeks: [Week] = (0..<calendarWeeks).map { w in
            let start = firstMonday.adding(days: 7 * w, calendar: calendar)
            let days: [Mark] = (0..<7).map { d in
                let day = start.adding(days: d, calendar: calendar)
                if day > today { return .future }
                return strongest(byDay[day] ?? [])
            }
            return Week(start: start, days: days)
        }
        let sessionsLogged = done(from: firstMonday, days: 7 * calendarWeeks)

        // This week and the streak.
        var thisWeekDone = done(from: thisMonday)
        var thisWeekPlanned = 0
        var planWeek: Int?
        var streak = 0
        if let plan {
            let planned: (PlanWeek) -> Int = { $0.sessions.filter { $0.kind != .rest && $0.status != .removed }.count }
            if let week = plan.weeks.last(where: { $0.startDate <= today }),
               today < week.startDate.adding(days: 7, calendar: calendar) {
                planWeek = week.number
                thisWeekPlanned = planned(week)
                thisWeekDone = done(from: week.startDate)
            }
            let finished = plan.weeks.filter { $0.startDate.adding(days: 7, calendar: calendar) <= today }
            for week in finished.sorted(by: { $0.startDate > $1.startDate }) {
                let p = planned(week)
                if p == 0 { continue }
                if onPlan(done: done(from: week.startDate), planned: p) { streak += 1 } else { break }
            }
            if thisWeekPlanned > 0, onPlan(done: thisWeekDone, planned: thisWeekPlanned) { streak += 1 }
        } else {
            // No plan: a week with two or more workouts keeps the streak.
            for week in weeks.reversed() {
                let n = done(from: week.start)
                if n >= 2 { streak += 1 } else if week.start != thisMonday { break }
            }
        }

        // Race and stations.
        let prediction = plan?.prediction
        let goalSeconds = plan?.goal?.targetSeconds
        var weeksToRace: Int?
        if let race = plan?.goal?.raceDate {
            let days = today.days(until: race, calendar: calendar)
            if days >= 0 { weeksToRace = Int((Double(days) / 7).rounded(.up)) }
        }
        let stations: [Station] = Stations.names.enumerated().map { i, name in
            let p = at(prediction?.stationSeconds, i)
            let t = at(plan?.targets?.stationSeconds, i)
            var gap = at(prediction?.stationGapSeconds, i)
            if gap == nil, let p, let t { gap = p - t }
            return Station(index: i, name: name, predictedSeconds: p, targetSeconds: t, gapSeconds: gap)
        }
        let focus = focusStation(stations)
        let support = focus.map { supportBlocks(for: $0, plan: plan, today: today, calendar: calendar) } ?? []

        // Goals.
        var goals: [Goal] = []
        if let g = raceGoal(predicted: prediction?.totalSeconds, goal: goalSeconds) { goals.append(g) }
        if let f = focus, let g = stationGoal(stations[f]) { goals.append(g) }
        if let plan, let n = planWeek, let phase = plan.phase(ofWeek: n) {
            let phaseWeeks = phase.weeks
            let total = phaseWeeks.reduce(0) { $0 + $1.sessions.filter { $0.kind != .rest && $0.status != .removed }.count }
            if let first = phaseWeeks.map(\.startDate).min(), total > 0 {
                let doneCount = min(total, done(from: first, days: 7 * phaseWeeks.count))
                goals.append(Goal(id: "phase", title: "Finish the \(phase.name) phase",
                                  detail: "\(doneCount) of \(total) sessions",
                                  fraction: Double(doneCount) / Double(total), done: doneCount >= total, kind: .strength))
            }
        }

        // Badges.
        let finishedPhase = plan.flatMap { p in planWeek.flatMap { n in p.phases.last { $0.lastWeek < n } } }
        let firstPhaseName = plan?.phases.first?.name ?? "Base"
        let badges = makeBadges(
            anyWorkout: !counted.isEmpty,
            anyStations: counted.contains { mark(forKind: $0.kind) == .stations },
            streak: streak,
            phaseName: finishedPhase?.name ?? firstPhaseName,
            phaseDone: finishedPhase != nil,
            allStations: stations.allSatisfy { $0.score != nil && $0.onPace }
        )

        return ProgressSummary(
            weeks: weeks, sessionsLogged: sessionsLogged, streakWeeks: streak,
            thisWeekDone: thisWeekDone, thisWeekPlanned: thisWeekPlanned,
            planWeek: planWeek, planWeeks: plan?.weeks.count ?? 0, weeksToRace: weeksToRace,
            predictedSeconds: prediction?.totalSeconds, goalSeconds: goalSeconds,
            stations: stations, focus: focus, support: support, goals: goals, badges: badges
        )
    }

    // MARK: Pieces

    static func onPlan(done: Int, planned: Int) -> Bool {
        planned > 0 && done >= Int((Double(planned) * streakShare).rounded(.up))
    }

    static func monday(of day: LocalDay, calendar: Calendar = .current) -> LocalDay {
        let weekday = calendar.component(.weekday, from: day.date(calendar: calendar)) // 1 is Sunday
        return day.adding(days: -((weekday + 5) % 7), calendar: calendar)
    }

    static func mark(forKind kind: String) -> Mark {
        switch TrainingKind(rawValue: kind) ?? .run {
        case .strength: .strength
        case .stations: .stations
        case .recovery: .recovery
        case .rest: .none
        case .run: .run
        }
    }

    /// Several workouts on one day show the hardest one.
    static func strongest(_ marks: [Mark]) -> Mark {
        for m in [Mark.stations, .strength, .run, .recovery] where marks.contains(m) { return m }
        return .none
    }

    static func focusStation(_ stations: [Station]) -> Int? {
        stations.filter { ($0.gapSeconds ?? 0) > 0 }.max { ($0.gapSeconds ?? 0) < ($1.gapSeconds ?? 0) }?.index
    }

    /// Words in a block's name that mean it works a station, in race order.
    static let stationWords: [Set<String>] = [
        ["ski", "skierg"],
        ["sled", "push"],
        ["sled", "pull", "rope"],
        ["burpee", "burpees", "broad"],
        ["row", "rowing", "rower"],
        ["farmer", "farmers", "carry", "grip"],
        ["lunge", "lunges"],
        ["wall", "thruster", "thrusters"],
    ]

    static func supportBlocks(for station: Int, plan: PlanTree?, today: LocalDay,
                              calendar: Calendar = .current) -> [Support] {
        guard let plan, station < stationWords.count else { return [] }
        let words = stationWords[station]
        let end = today.adding(days: 14, calendar: calendar)
        var seen: Set<String> = []
        var out: [Support] = []
        let sessions = plan.weeks.flatMap(\.sessions)
            .filter { $0.status == .planned && $0.scheduledOn >= today && $0.scheduledOn < end }
            .sorted { $0.scheduledOn < $1.scheduledOn }
        for session in sessions {
            for block in session.blocks {
                let tokens = Set(block.label.lowercased().split { !$0.isLetter }.map(String.init))
                guard !tokens.isDisjoint(with: words), !seen.contains(block.label.lowercased()) else { continue }
                seen.insert(block.label.lowercased())
                out.append(Support(id: block.id, label: block.label, day: session.scheduledOn))
                if out.count == 3 { return out }
            }
        }
        return out
    }

    static func raceGoal(predicted: Int?, goal: Int?) -> Goal? {
        guard let predicted, let goal, predicted > 0 else { return nil }
        let done = predicted <= goal
        return Goal(id: "race", title: "Finish under \(RaceTime.format(goal))",
                    detail: done ? "On pace" : "\(RaceTime.format(predicted)) now",
                    fraction: min(1, Double(goal) / Double(predicted)), done: done, kind: .run)
    }

    static func stationGoal(_ s: Station) -> Goal? {
        guard let p = s.predictedSeconds, let t = s.targetSeconds, p > 0 else { return nil }
        return Goal(id: "station-\(s.index)", title: "\(s.name) under \(Pace.format(t))",
                    detail: "\(Pace.format(p)) now", fraction: min(1, Double(t) / Double(p)),
                    done: p <= t, kind: .stations)
    }

    static func makeBadges(anyWorkout: Bool, anyStations: Bool, streak: Int, phaseName: String,
                           phaseDone: Bool, allStations: Bool) -> [Badge] {
        [
            Badge(id: "first", title: "First workout", symbol: "figure.run", earned: anyWorkout),
            Badge(id: "stations", title: "First station day", symbol: "flag.checkered", earned: anyStations),
            Badge(id: "streak", title: "4-week streak", symbol: "calendar", earned: streak >= 4),
            Badge(id: "phase", title: "\(phaseName) complete", symbol: "star.fill", earned: phaseDone),
            Badge(id: "allStations", title: "All 8 on pace", symbol: "trophy.fill", earned: allStations),
        ]
    }

    private static func at(_ values: [Int]?, _ i: Int) -> Int? {
        guard let values, values.indices.contains(i) else { return nil }
        return values[i]
    }
}

// MARK: - Sample (guests exploring the app)

public extension ProgressSummary {
    static func sample(_ s: SamplePlan, today: LocalDay = .today, calendar: Calendar = .current) -> ProgressSummary {
        let thisMonday = monday(of: today, calendar: calendar)
        let firstMonday = thisMonday.adding(days: -7 * (calendarWeeks - 1), calendar: calendar)
        let pattern: [Mark] = [.run, .strength, .none, .run, .strength, .stations, .none]
        let weeks: [Week] = (0..<calendarWeeks).map { w in
            let start = firstMonday.adding(days: 7 * w, calendar: calendar)
            let days: [Mark] = (0..<7).map { d in
                let day = start.adding(days: d, calendar: calendar)
                if day > today { return .future }
                if w < 5 { return .none }   // the plan started seven weeks ago
                if w == 8, d == 3 { return .none }
                return pattern[d]
            }
            return Week(start: start, days: days)
        }
        let logged = weeks.flatMap(\.days).filter { ![.none, .future].contains($0) }.count
        // Nominal station targets (seconds) for a 1:25 finish.
        let targets = [270, 180, 270, 240, 285, 120, 300, 330]
        let stations: [Station] = Stations.names.enumerated().map { i, name in
            let onPace = s.stationsOnPace.indices.contains(i) ? s.stationsOnPace[i] : true
            let p = onPace ? Int(Double(targets[i]) * 0.95) : Int(Double(targets[i]) * 1.2)
            return Station(index: i, name: name, predictedSeconds: p, targetSeconds: targets[i], gapSeconds: p - targets[i])
        }
        let focus = focusStation(stations)
        var goals: [Goal] = []
        if let g = raceGoal(predicted: s.predictedSeconds, goal: s.goalSeconds) { goals.append(g) }
        if let f = focus, let g = stationGoal(stations[f]) { goals.append(g) }
        let done = s.thisWeek.filter(\.done).count
        let planned = s.thisWeek.filter { $0.kind != .rest }.count
        let support = [Support(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                               label: "Sled push", day: thisMonday.adding(days: 1, calendar: calendar))]
        return ProgressSummary(
            weeks: weeks, sessionsLogged: logged, streakWeeks: 6,
            thisWeekDone: done, thisWeekPlanned: planned,
            planWeek: s.currentWeek, planWeeks: s.totalWeeks,
            weeksToRace: Int((Double(s.daysToRace()) / 7).rounded(.up)),
            predictedSeconds: s.predictedSeconds, goalSeconds: s.goalSeconds,
            stations: stations, focus: focus, support: support, goals: goals,
            badges: makeBadges(anyWorkout: true, anyStations: true, streak: 6, phaseName: "Base",
                               phaseDone: true, allStations: false)
        )
    }
}
