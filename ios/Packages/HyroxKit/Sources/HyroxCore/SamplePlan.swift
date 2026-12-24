import Foundation

/// The sample plan people explore before answering any questions
/// (screens V2, "Explore first"). Everything here is illustrative.
public struct SamplePlan: Sendable {
    public struct Session: Identifiable, Sendable, Hashable {
        public var id: String
        public var day: String
        public var kind: TrainingKind
        public var title: String
        public var detail: String
        public var minutes: Int
        public var why: String
        public var done: Bool

        /// The session's exercises, as a real plan has them.
        public var blocks: [PlanBlock] { SamplePlan.exercises[id] ?? [] }
    }

    private static let exercises: [String: [PlanBlock]] = {
        func block(_ position: Int, _ id: String, _ label: String, sets: Int? = nil, reps: Int? = nil, m: Int? = nil,
                   s: Int? = nil, kg: Double? = nil, pace: Int? = nil, effort: Int? = nil, notes: String? = nil) -> PlanBlock {
            PlanBlock(id: UUID(), position: position, exerciseId: id, label: label, sets: sets, reps: reps, distanceM: m,
                      durationS: s, loadKg: kg, targetPaceSKm: pace, targetRpe: effort, notes: notes)
        }
        return [
            "mon": [block(1, "run", "Easy run", m: 8000, effort: 4, notes: "You should be able to talk")],
            "tue": [block(1, "back_squat", "Back squat", sets: 4, reps: 8, kg: 60),
                    block(2, "romanian_deadlift", "Romanian deadlift", sets: 3, reps: 10, kg: 50),
                    block(3, "sled_push", "Sled push", sets: 4, m: 25, effort: 7)],
            "wed": [block(1, "run", "Warm-up jog", s: 600, effort: 3),
                    block(2, "run", "Run", sets: 4, m: 1000, pace: 300),
                    block(3, "wall_balls", "Wall balls", sets: 4, reps: 20, kg: 6, notes: "Straight after each run"),
                    block(4, "mobility", "Cool-down stretch", s: 300, effort: 2)],
            "thu": [block(1, "bike", "Easy spin", s: 1800, effort: 3),
                    block(2, "mobility", "Hips and ankles", s: 600, effort: 2)],
            "fri": [block(1, "run", "Warm-up jog", s: 600, effort: 3),
                    block(2, "run", "Intervals", sets: 6, m: 1000, pace: 285, notes: "Walk 90 seconds between"),
                    block(3, "run", "Cool-down jog", s: 300, effort: 2)],
            "sat": [block(1, "run", "Run", sets: 4, m: 1000, pace: 295, notes: "One before each station"),
                    block(2, "skierg", "SkiErg", m: 1000),
                    block(3, "sled_push", "Sled push", m: 50),
                    block(4, "sled_pull", "Sled pull", m: 50),
                    block(5, "burpee_broad_jump", "Burpee broad jumps", m: 80)],
        ]
    }()

    public struct Phase: Identifiable, Sendable, Hashable {
        public var id: String { name }
        public var name: String
        public var weeks: ClosedRange<Int>
    }

    public struct Segment: Identifiable, Sendable, Hashable {
        public var id: String { name }
        public var name: String
        public var kind: TrainingKind
        /// Predicted minus target time, in seconds. Positive means time to find.
        public var gapSeconds: Int
    }

    public var raceName: String
    public var raceDate: Date
    public var division: String
    public var goalSeconds: Int
    public var predictedSeconds: Int
    public var currentWeek: Int
    public var totalWeeks: Int
    public var phases: [Phase]
    public var thisWeek: [Session]
    public var todayIndex: Int
    /// Predicted finish time per week so far, for the progress chart.
    public var predictedTrend: [Int]
    public var segments: [Segment]
    /// Per station, in race order: is it on goal pace? Drives the race ring.
    public var stationsOnPace: [Bool] = [true, false, true, true, true, true, true, false]

    public var today: Session { thisWeek[todayIndex] }

    public var weekAdherence: Double {
        let due = thisWeek.prefix(todayIndex).filter { $0.kind != .rest }
        guard !due.isEmpty else { return 1 }
        return Double(due.filter(\.done).count) / Double(due.count)
    }

    public var currentPhase: Phase? {
        phases.first { $0.weeks.contains(currentWeek) }
    }

    public func daysToRace(from now: Date = .now, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: now)
        let end = calendar.startOfDay(for: raceDate)
        return max(0, calendar.dateComponents([.day], from: start, to: end).day ?? 0)
    }

    public static func racer(now: Date = .now) -> SamplePlan {
        let raceDate = Calendar.current.date(byAdding: .day, value: 7 * 7 + 3, to: now) ?? now
        return SamplePlan(
            raceName: "Sample race, Chicago",
            raceDate: raceDate,
            division: "Open, Singles",
            goalSeconds: 85 * 60,
            predictedSeconds: 88 * 60 + 40,
            currentWeek: 5,
            totalWeeks: 12,
            phases: [
                Phase(name: "Base", weeks: 1...4),
                Phase(name: "Build", weeks: 5...8),
                Phase(name: "Peak", weeks: 9...10),
                Phase(name: "Taper", weeks: 11...12),
            ],
            thisWeek: [
                Session(id: "mon", day: "Mon", kind: .run, title: "Easy run", detail: "8 km at conversational pace", minutes: 45,
                        why: "Builds the aerobic base that carries you through 8 km of running.", done: true),
                Session(id: "tue", day: "Tue", kind: .strength, title: "Lower body strength", detail: "Squat, RDL, sled push", minutes: 55,
                        why: "Sled push and lunges need leg strength under fatigue.", done: true),
                Session(id: "wed", day: "Wed", kind: .stations, title: "Compromised running", detail: "4 rounds: 1 km run + wall balls", minutes: 50,
                        why: "Practises running well straight off a station, like race day.", done: false),
                Session(id: "thu", day: "Thu", kind: .recovery, title: "Mobility and easy spin", detail: "30 minutes bike, hips and ankles", minutes: 40,
                        why: "Keeps you fresh for Friday's intervals.", done: false),
                Session(id: "fri", day: "Fri", kind: .run, title: "Threshold intervals", detail: "6 x 1 km at goal race pace", minutes: 50,
                        why: "Your 1 km splits are where most time is lost; this targets them.", done: false),
                Session(id: "sat", day: "Sat", kind: .stations, title: "Half simulation", detail: "4 runs and 4 stations at race effort", minutes: 60,
                        why: "Rehearses pacing and transitions in the roxzone.", done: false),
                Session(id: "sun", day: "Sun", kind: .rest, title: "Rest", detail: "Sleep, walk, eat well", minutes: 0,
                        why: "Adaptation happens on rest days.", done: false),
            ],
            todayIndex: 2,
            predictedTrend: [93 * 60 + 20, 92 * 60 + 5, 90 * 60 + 50, 89 * 60 + 30, 88 * 60 + 40],
            segments: [
                Segment(name: "Running", kind: .run, gapSeconds: 110),
                Segment(name: "Sled push", kind: .strength, gapSeconds: 45),
                Segment(name: "Wall balls", kind: .stations, gapSeconds: 40),
                Segment(name: "Roxzone", kind: .recovery, gapSeconds: 25),
            ]
        )
    }
}

public enum RaceTime {
    /// 5300 -> "1:28:20"
    public static func format(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    /// "4:35" -> 275, "1:32:10" -> 5530. nil for anything else.
    public static func parse(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        let numbers = parts.map { Int($0) }
        guard numbers.allSatisfy({ $0 != nil }) else { return nil }
        let n = numbers.map { $0! }
        guard n.dropFirst().allSatisfy({ (0..<60).contains($0) }), n[0] >= 0 else { return nil }
        let total = n.reduce(0) { $0 * 60 + $1 }
        return total > 0 ? total : nil
    }
}
