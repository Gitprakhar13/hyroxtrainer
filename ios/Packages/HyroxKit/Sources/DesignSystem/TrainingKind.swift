import HyroxCore
import SwiftUI

/// Each kind of training has one color and one icon everywhere in the app
/// (V4): run blue, strength teal, Hyrox sim indigo, recovery sky, rest grey.
/// Green is kept for "done" and "on pace".
public extension TrainingKind {
    var symbol: String {
        switch self {
        case .run: "figure.run"
        case .strength: "dumbbell.fill"
        case .stations: "bolt.fill"
        case .recovery: "leaf.fill"
        case .rest: "moon.fill"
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

    /// Light tile background.
    var tint: Color {
        switch self {
        case .run: Palette.blueTint
        case .strength: Palette.tealTint
        case .stations: Palette.simTint
        case .recovery: Palette.recoveryTint
        case .rest: Palette.restTint
        }
    }
}
