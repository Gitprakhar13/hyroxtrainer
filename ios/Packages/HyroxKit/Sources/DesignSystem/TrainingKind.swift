import HyroxCore
import SwiftUI

/// Each kind of training has one icon everywhere in the app.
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
}
