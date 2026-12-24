import Foundation

/// The plan questions as far as the person got, kept on the phone so closing
/// them never loses an answer. Cleared once a plan starts or on sign out.
public struct IntakeDraft: Codable, Equatable, Sendable {
    public var answers = IntakeAnswers()
    public var step = 0
    public var hasRace = true
    public var raceDate: Date
    public var targetMinutes = 90
    public var finishText = ""
    public var stationText = Array(repeating: "", count: 8)
    public var body: BodyMeasures

    public init(now: Date = .now, units: BodyMeasures.Units = .local()) {
        raceDate = Calendar.current.date(byAdding: .weekOfYear, value: 14, to: now) ?? now
        body = BodyMeasures(units: units)
    }

    /// The answers to send, with the pickers and typed times folded in.
    public var toSend: IntakeAnswers {
        var a = answers
        a.raceDate = hasRace ? raceDate : nil
        if case .target = a.goal { a.goal = .target(seconds: targetMinutes * 60) }
        a.lastFinishSeconds = RaceTime.parse(finishText)
        a.lastStationSeconds = stationText.map { RaceTime.parse($0) }
        a.heightCm = body.heightCm
        a.weightKg = body.weightKg
        return a
    }
}

/// Height and weight as the person types them. Plans use centimetres and
/// kilograms, so feet, inches and pounds are converted on the way out.
public struct BodyMeasures: Codable, Equatable, Sendable {
    public enum Units: String, Codable, CaseIterable, Sendable {
        case us, metric

        /// Feet, inches and pounds in the US, metric elsewhere.
        public static func local(_ locale: Locale = .current) -> Units {
            locale.measurementSystem == .us ? .us : .metric
        }
    }

    public private(set) var units: Units
    public var feet: Int?
    public var inches: Int?
    public var pounds: Int?
    public var centimetres: Int?
    public var kilograms: Int?

    public init(units: Units) { self.units = units }

    public var heightCm: Int? {
        guard units == .us else { return centimetres }
        return feet.map { Int((Double($0 * 12 + (inches ?? 0)) * 2.54).rounded()) }
    }

    public var weightKg: Int? {
        guard units == .us else { return kilograms }
        return pounds.map { Int((Double($0) * 0.45359237).rounded()) }
    }

    /// Changes units and carries over what was typed.
    public mutating func use(_ new: Units) {
        guard new != units else { return }
        let height = heightCm, weight = weightKg
        units = new
        switch new {
        case .us:
            let total = height.map { Int((Double($0) / 2.54).rounded()) }
            feet = total.map { $0 / 12 }
            inches = total.map { $0 % 12 }
            pounds = weight.map { Int((Double($0) / 0.45359237).rounded()) }
        case .metric:
            centimetres = height
            kilograms = weight
        }
    }
}
