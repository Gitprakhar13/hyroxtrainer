import HyroxCore
import SwiftUI

/// Each kind of training has one color and one icon everywhere in the app:
/// run blue, strength teal, race prep indigo, recovery sky, rest grey.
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
        case .strength: Palette.teal
        case .stations: Palette.sim
        case .recovery: Palette.recovery
        case .rest: Palette.rest
        }
    }
}
