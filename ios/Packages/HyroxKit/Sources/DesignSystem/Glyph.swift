import HyroxCore
import SwiftUI
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// The app's own icons for training: the kit, the move, or the tab. Drawn in
/// `design/system/icons` and turned into Swift by `scripts/build-icons.py`.
/// Small controls (back, close, share, a check) stay SF Symbols.
public enum Glyph: String, CaseIterable, Sendable {
    // The eight stations, in race order
    case skiErg, sledPush, sledPull, burpeeBroadJump, row, farmersCarry, sandbagLunge, wallBall
    // Kinds of training
    case run, strength, racePrep, recovery, rest, bike
    // Tabs and people
    case today, plan, progress, friends, profile, coach

    public static let stations: [Glyph] = [.skiErg, .sledPush, .sledPull, .burpeeBroadJump, .row, .farmersCarry, .sandbagLunge, .wallBall]

    /// The icon for an exercise in the catalog, when it has its own.
    public init?(exerciseID: String?) {
        switch exerciseID {
        case "skierg": self = .skiErg
        case "sled_push": self = .sledPush
        case "sled_pull": self = .sledPull
        case "burpee_broad_jump", "burpee": self = .burpeeBroadJump
        case "row": self = .row
        case "farmers_carry", "farmer_hold", "suitcase_hold": self = .farmersCarry
        case "sandbag_lunges", "walking_lunge": self = .sandbagLunge
        case "wall_balls": self = .wallBall
        case "run": self = .run
        case "bike": self = .bike
        case "mobility": self = .recovery
        default: return nil
        }
    }

    /// The tile behind the white icon. The same in light and dark, and always
    /// dark enough for white to read.
    public var tile: Color {
        if let station = Self.stations.firstIndex(of: self) { return Palette.stationTiles[station] }
        switch self {
        case .run: return Palette.tileRun
        case .strength: return Palette.tileStrength
        case .racePrep: return Palette.tileRacePrep
        case .recovery, .bike: return Palette.tileRecovery
        case .rest: return Palette.tileRest
        default: return Palette.hero
        }
    }

    /// One shape of an icon. `soft` is the quiet part, `cut` is cut out of
    /// the shapes under it.
    struct Layer {
        enum Role { case main, soft, cut }
        let role: Role
        let path: Path

        init(_ role: Role, stroke: CGFloat? = nil, round: Bool = true, _ data: String) {
            self.role = role
            let outline = Path(glyph: data)
            path = stroke.map {
                outline.strokedPath(StrokeStyle(lineWidth: $0, lineCap: round ? .round : .butt, lineJoin: round ? .round : .miter))
            } ?? outline
        }

        var opacity: Double { role == .soft ? 0.55 : 1 }
    }

    /// Every icon, read once.
    static let drawings: [Glyph: [Layer]] = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.layers) })
    var drawing: [Layer] { Self.drawings[self] ?? [] }

    /// A tab bar picture, which takes the bar's own colours.
    @MainActor public var tabImage: Image {
        #if canImport(UIKit) && !os(watchOS)
        let side: CGFloat = 26
        let picture = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let cg = context.cgContext
            cg.scaleBy(x: side / 48, y: side / 48)
            for layer in drawing {
                cg.setBlendMode(layer.role == .cut ? .clear : .normal)
                cg.setFillColor(UIColor.black.withAlphaComponent(layer.opacity).cgColor)
                cg.addPath(layer.path.cgPath)
                cg.fillPath()
            }
        }
        return Image(uiImage: picture.withRenderingMode(.alwaysTemplate))
        #else
        return Image(systemName: "circle")
        #endif
    }
}

extension Path {
    /// Reads the generated path data: absolute M, L, C and Z only.
    init(glyph data: String) {
        self.init()
        var numbers: [CGFloat] = []
        var command: Character?
        func point(_ i: Int) -> CGPoint { CGPoint(x: numbers[i], y: numbers[i + 1]) }
        for piece in data.split(separator: " ") {
            var text = piece
            if let first = text.first, first.isLetter {
                command = first
                text = text.dropFirst()
            }
            if let n = Double(text) { numbers.append(CGFloat(n)) }
            switch (command, numbers.count) {
            case ("M", 2): move(to: point(0))
            case ("L", 2): addLine(to: point(0))
            case ("C", 6): addCurve(to: point(4), control1: point(0), control2: point(2))
            case ("Z", _): closeSubpath()
            default: continue
            }
            numbers = []
        }
    }
}

private struct GlyphShape: Shape {
    let path: Path
    func path(in rect: CGRect) -> Path {
        path.applying(CGAffineTransform(scaleX: rect.width / 48, y: rect.height / 48))
    }
}

/// An icon on its own, in the current foreground colour.
public struct GlyphView: View {
    private let glyph: Glyph
    private let size: CGFloat

    public init(_ glyph: Glyph, size: CGFloat) {
        self.glyph = glyph
        self.size = size
    }

    public var body: some View {
        ZStack {
            ForEach(Array(glyph.drawing.enumerated()), id: \.offset) { _, layer in
                GlyphShape(path: layer.path).fill()
                    .opacity(layer.opacity)
                    .blendMode(layer.role == .cut ? .destinationOut : .normal)
            }
        }
        .compositingGroup()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
