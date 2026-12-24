import Foundation

/// The steps that build a plan: race, goal, running, then about you
/// (experience, body, injuries) and your last Hyrox (optional). Injuries
/// and limits are health data and are sent only with consent.
public struct IntakeAnswers: Codable, Equatable, Sendable {
    public enum Format: String, CaseIterable, Sendable, Codable { case singles, doubles, relay }
    public enum Division: String, CaseIterable, Sendable, Codable { case open, pro }
    public enum Category: String, CaseIterable, Sendable, Codable { case women, men }

    public enum GoalChoice: Equatable, Sendable, Codable {
        /// First race, get to the finish line: Finisher tier.
        case finish
        /// A time to beat: Racer tier.
        case target(seconds: Int)
    }

    /// Five km time bands, shown as tiles. nil = "Not sure".
    public enum FiveKBand: Int, CaseIterable, Sendable, Identifiable, Codable {
        case under20, from20to25, from25to30, from30to35, over35

        public var id: Int { rawValue }

        public var label: String {
            switch self {
            case .under20: "Under 20 minutes"
            case .from20to25: "20 to 25 minutes"
            case .from25to30: "25 to 30 minutes"
            case .from30to35: "30 to 35 minutes"
            case .over35: "Over 35 minutes"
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

    // About you
    public enum Experience: String, CaseIterable, Sendable, Codable { case firstRace, someRaces, manyRaces
        public var label: String {
            switch self {
            case .firstRace: "First Hyrox"
            case .someRaces: "1 or 2 races"
            case .manyRaces: "3 or more"
            }
        }
    }
    /// Body areas the plan keeps load off. Names match the exercise catalog.
    public enum BodyArea: String, CaseIterable, Sendable, Identifiable, Codable { case knees, back, shoulders, hips, ankles, wrists
        public var id: String { rawValue }
        public var label: String { rawValue.capitalized }
    }
    public var experience: Experience = .firstRace
    public var age: Int?
    public var heightCm: Int?
    public var weightKg: Int?
    public var injuries: Set<BodyArea> = []
    /// A doctor asked you to keep effort moderate: caps effort at RPE 7.
    public var keepEffortModerate = false
    /// Use injuries and limits to shape the plan (health data consent).
    public var useHealthInfo = true

    // Your last Hyrox (optional)
    public var lastFinishSeconds: Int?
    /// Seconds per station, in race order. nil where not known.
    public var lastStationSeconds: [Int?] = Array(repeating: nil, count: 8)

    public init() {}

    /// Constraints to send, or nil when there are none or no consent.
    public var constraints: CreatePlanRequest.Constraints? {
        guard useHealthInfo, !injuries.isEmpty || keepEffortModerate else { return nil }
        return .init(avoidBodyAreas: injuries.isEmpty ? nil : injuries.map(\.rawValue).sorted(),
                     intensityCap: keepEffortModerate ? 7 : nil)
    }

    /// Full splits when the finish time and all 8 stations are known: the
    /// run time is split evenly and Roxzone is about 7% of the finish.
    public var pastSplits: CreatePlanRequest.PastSplits? {
        guard let finish = lastFinishSeconds else { return nil }
        let stations = lastStationSeconds.compactMap { $0 }
        guard stations.count == 8 else { return nil }
        let roxzone = Int(Double(finish) * 0.07)
        let runTotal = finish - stations.reduce(0, +) - roxzone
        guard runTotal >= 8 * 150 else { return nil } // faster than 2:30/km is a typo
        return .init(runs: Array(repeating: runTotal / 8, count: 8), stations: stations, roxzone: roxzone)
    }

    /// Station times without a full race become station benchmarks.
    var stationBenchmarks: [String: Int]? {
        guard pastSplits == nil else { return nil }
        let known = lastStationSeconds.enumerated().compactMap { i, s in s.map { ("\(i + 1)", $0) } }
        return known.isEmpty ? nil : Dictionary(uniqueKeysWithValues: known)
    }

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

    /// Experience, age, height, weight and sex for the coach, only when the
    /// person lets the plan use their health info.
    public var athlete: CreatePlanRequest.Athlete? {
        guard useHealthInfo else { return nil }
        let experience = switch self.experience {
        case .firstRace: "first_race"
        case .someRaces: "some_races"
        case .manyRaces: "many_races"
        }
        return .init(experience: experience, age: age, heightCm: heightCm, weightKg: weightKg, sex: category.rawValue)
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
            benchmarks: fiveK == nil && stationBenchmarks == nil ? nil
                : .init(fiveKmS: fiveK?.seconds, stationsS: stationBenchmarks),
            pastSplits: pastSplits,
            constraints: constraints,
            athlete: athlete
        )
    }
}
