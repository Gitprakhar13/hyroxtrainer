import Foundation

/// The three quick steps that build a plan (screens V2): race, goal,
/// running. Everything else (splits, injuries, gym) is optional and lives
/// in Profile as "sharpen your plan".
public struct IntakeAnswers: Equatable, Sendable {
    public enum Format: String, CaseIterable, Sendable { case singles, doubles, relay }
    public enum Division: String, CaseIterable, Sendable { case open, pro }
    public enum Category: String, CaseIterable, Sendable { case women, men }

    public enum GoalChoice: Equatable, Sendable {
        /// First race, get to the finish line: Finisher tier.
        case finish
        /// A time to beat: Racer tier.
        case target(seconds: Int)
    }

    /// Five km time bands, shown as tiles. nil = "Not sure".
    public enum FiveKBand: Int, CaseIterable, Sendable, Identifiable {
        case under20, from20to25, from25to30, from30to35, over35

        public var id: Int { rawValue }

        public var label: String {
            switch self {
            case .under20: "Under 20 min"
            case .from20to25: "20-25 min"
            case .from25to30: "25-30 min"
            case .from30to35: "30-35 min"
            case .over35: "35+ min"
            }
        }

        /// Middle of the band, in seconds, sent as the 5 km benchmark.
        public var seconds: Int {
            switch self {
            case .under20: 19 * 60
            case .from20to25: 22 * 60 + 30
            case .from25to30: 27 * 60 + 30
            case .from30to35: 32 * 60 + 30
            case .over35: 38 * 60
            }
        }
    }

    public var raceDate: Date?
    public var format: Format = .singles
    public var division: Division = .open
    public var category: Category = .men
    public var goal: GoalChoice = .finish
    public var fiveK: FiveKBand?
    public var daysPerWeek: Int = 4
    public var maxSessionMinutes: Int = 75

    public init() {}

    public static let goalTimeChoices: [Int] = [60, 70, 80, 90, 100, 110, 120, 135, 150].map { $0 * 60 }

    public var tier: String {
        if case .finish = goal { return "finisher" }
        return "racer"
    }

    /// Step 1 needs a race date in the future (or none).
    public func raceDateProblem(today: LocalDay = .today, calendar: Calendar = .current) -> String? {
        guard let raceDate else { return nil }
        let day = LocalDay(raceDate, calendar: calendar)
        if day <= today { return "Pick a race date after today." }
        if today.days(until: day, calendar: calendar) < 14 { return "Plans need at least two weeks before the race." }
        return nil
    }

    public func request(today: LocalDay = .today, calendar: Calendar = .current) -> CreatePlanRequest {
        let raceDay = raceDate.map { LocalDay($0, calendar: calendar) }
        let target: Int? = {
            if case .target(let s) = goal { return s }
            return nil
        }()
        return CreatePlanRequest(
            name: raceDay == nil ? "Training block" : "Race plan",
            tier: tier,
            startDate: today,
            daysPerWeek: daysPerWeek,
            maxSessionMinutes: maxSessionMinutes,
            goal: .init(type: target == nil ? "finish" : "target", targetSeconds: target, raceDate: raceDay,
                        format: format.rawValue, division: division.rawValue, weightClass: category.rawValue),
            benchmarks: fiveK.map { .init(oneKmS: nil, fiveKmS: $0.seconds) }
        )
    }
}
