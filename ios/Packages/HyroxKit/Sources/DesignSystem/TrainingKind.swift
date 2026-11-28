import HyroxCore
import SwiftUI

/// Each kind of training has one color and one icon everywhere in the app:
/// run blue, strength orange, stations purple, recovery teal.
public extension TrainingKind {
    var symbol: String {
        switch self {
        case .run: "figure.run"
        case .strength: "dumbbell.fill"
        case .stations: "flag.checkered"
        case .recovery: "leaf.fill"
        case .rest: "moon.zzz.fill"
        }
    }

    /// Strong color for icons, rings and chart marks.
    var color: Color {
        switch self {
        case .run: Palette.blue
        case .strength: Palette.orange
        case .stations: Palette.purple
        case .recovery: Palette.teal
        case .rest: Palette.textSecondary
        }
    }

    /// Light card background.
    var tint: Color {
        switch self {
        case .run: Palette.blueTint
        case .strength: Palette.orangeTint
        case .stations: Palette.purpleTint
        case .recovery: Palette.tealTint
        case .rest: Palette.surfaceMuted
        }
    }
}
