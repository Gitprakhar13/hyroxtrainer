import HyroxCore
import SwiftUI

/// Each kind of training has one color and one icon everywhere in the app:
/// run blue, strength orange, race prep magenta, recovery green, rest grey.
/// Green is kept for "done" and "on pace".
public extension TrainingKind {
    var glyph: Glyph {
        switch self {
        case .run: .run
        case .strength: .strength
        case .stations: .racePrep
        case .recovery: .recovery
        case .rest: .rest
        }
    }

    /// Strong color for icons, rings and chart marks.
    var color: Color {
        switch self {
        case .run: Palette.accent
        case .strength: Palette.strength
        case .stations: Palette.stationsKind
        case .recovery: Palette.recovery
        case .rest: Palette.rest
        }
    }

    /// The same colour for words, dark enough to read at small sizes.
    var textColor: Color {
        switch self {
        case .run: Palette.accentText
        case .strength: Palette.strengthText
        case .stations: Palette.stationsKind
        case .recovery: Palette.recoveryText
        case .rest: Palette.textSecondary
        }
    }
}
