/// The kinds of training a session can be. Colors and icons live in
/// DesignSystem so this module stays UI-free.
public enum TrainingKind: String, CaseIterable, Codable, Sendable {
    case run, strength, stations, recovery, rest

    public var label: String {
        switch self {
        case .run: "Run"
        case .strength: "Strength"
        case .stations: "Stations"
        case .recovery: "Recovery"
        case .rest: "Rest"
        }
    }
}
