import SwiftUI
#if canImport(UIKit) && !os(watchOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// HyroxTrainer design system (design/system/design-language.md). The
/// ground is neutral and colour always means something:
/// - action: `accent`
/// - kind of work: `run`, `strength`, `stations`, `recovery`
/// - state: `success` (with a check), `danger` (with an icon)
/// - the one hero card per screen: `hero`, electric blue in both themes.
/// Older names (textPrimary, teal, sim, warning…) stay as aliases so the
/// whole app picks up the system.
public enum Palette {
    // Ground and ink
    public static let background = Color(light: 0xF5F7FB, dark: 0x000000)
    public static let card = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// Tiles inside a card: metric tiles, figure wells, inner panels.
    public static let surface2 = Color(light: 0xF1F4F9, dark: 0x2A2A2D)
    public static let textPrimary = Color(light: 0x1D1D1F, dark: 0xF5F5F7)
    public static let textSecondary = Color(light: 0x6E6E73, dark: 0x98989D)
    /// Placeholders and disabled only.
    public static let textTertiary = Color(light: 0x8E8E93, dark: 0x6C6C70)
    /// Ring and bar tracks, inactive dots, unselected chips.
    public static let fill = Color(light: 0xE8ECF2, dark: 0x2C2C2E)
    public static let separator = Color(light: 0xD1D1D6, dark: 0x38383A)

    // Action (blue). Also the Run colour.
    public static let accent = Color(light: 0x0A66D8, dark: 0x4C9AFF)
    public static let onAccent = Color(light: 0xFFFFFF, dark: 0x000000)
    public static let accentText = Color(light: 0x0A5BC4, dark: 0x6AAEFF)
    public static let blueTint = Color(light: 0xE6F0FD, dark: 0x0F2A4D)

    // Hero: the one electric blue card per screen.
    public static let hero = Color(hex: 0x2F3CF4)
    public static let heroDeep = Color(hex: 0x1F2BD1)
    /// The fill that rises behind the live workout (white on it is 5:1).
    public static let heroRise = Color(hex: 0x4452F5)
    public static let onHero = Color.white
    /// Units and details on hero (4.7:1).
    public static let onHeroSecondary = Color(hex: 0xD0D4FD)
    /// Chips and secondary buttons on hero.
    public static let onHeroFill = Color.white.opacity(0.16)

    // Kind of work
    public static let run = accent
    public static let strength = Color(light: 0x0B8478, dark: 0x4FD8C8)
    public static let strengthText = Color(light: 0x0B6F65, dark: 0x4FD8C8)
    public static let strengthTint = Color(light: 0xE0F5F2, dark: 0x0B3833)
    public static let stationsKind = Color(light: 0x3D5BD9, dark: 0x8DA2FF)
    public static let stationsTint = Color(light: 0xE8EEFF, dark: 0x1A2250)
    public static let recovery = Color(light: 0x0E8FC9, dark: 0x5CC8F5)
    /// Recovery colour for text under 24 pt.
    public static let recoveryText = Color(light: 0x0A7CB5, dark: 0x5CC8F5)
    public static let recoveryTint = Color(light: 0xE0F2FA, dark: 0x0B2E3D)
    public static let rest = Color(light: 0x8E8E93, dark: 0x98989D)
    public static let restTint = Color(light: 0xF2F2F7, dark: 0x2C2C2E)

    // State
    /// Done and on pace only, always with a check.
    public static let success = Color(light: 0x248A3D, dark: 0x30D158)
    public static let successText = Color(light: 0x1E7A36, dark: 0x30D158)
    public static let successTint = Color(light: 0xE3F5E8, dark: 0x0F3319)
    /// Behind, errors, Delete. Always with an icon or words.
    public static let danger = Color(light: 0xB4261A, dark: 0xFF6961)
    public static let dangerTint = Color(light: 0xFCEBE9, dark: 0x3A1512)
    public static let dangerBorder = Color(light: 0xF5C9C4, dark: 0x5C1F1A)
    /// The Apple Health heart, only where the app links to Health.
    public static let health = Color(light: 0xFF2D55, dark: 0xFF375F)

    // Aliases (older names)
    public static let teal = strength
    public static let tealText = strengthText
    public static let tealTint = strengthTint
    public static let green = success
    public static let greenText = successText
    public static let greenTint = successTint
    public static let sim = stationsKind
    public static let simTint = stationsTint
    public static let warning = danger
    public static let warningBorder = dangerBorder

    /// One color per station, in race order: SkiErg, sled push, sled pull,
    /// burpee broad jumps, row, farmers carry, sandbag lunges, wall balls.
    /// Dark mode uses brighter steps so the ramp reads on black cards.
    public static let stations: [Color] = zip(
        stationHex,
        [0x4C9AFF, 0x3FAEF0, 0x38C0E0, 0x3CCBCB, 0x42D3B4, 0x4AD89C, 0x55DA82, 0x5EDA6A]
    ).map { Color(light: UInt32($0.0), dark: UInt32($0.1)) }

    /// The light steps: white icons and numbers read on every one (4:1).
    private static let stationHex: [Int] = [0x1E6FE0, 0x1583D1, 0x0C89AE, 0x098B96, 0x0C8E7F, 0x158F6A, 0x209057, 0x2B9149]

    // Icon tiles: the same strong colours in light and dark, under white.
    public static let stationTiles = stationHex.map { Color(hex: UInt32($0)) }
    public static let tileRun = Color(hex: 0x0A66D8)
    public static let tileStrength = Color(hex: 0x0B8478)
    public static let tileRacePrep = Color(hex: 0x3D5BD9)
    public static let tileRecovery = Color(hex: 0x0B82B8)
    public static let tileRest = Color(hex: 0x74747E)
    public static let tileDone = Color(hex: 0x248A3D)
    public static let tileDanger = Color(hex: 0xB4261A)

    // The kit a figure uses: walls, benches, machines.
    public static let figureKit = Color(light: 0xC9CFDB, dark: 0x48484C)
    public static let figureKitDark = Color(light: 0xA6AFC0, dark: 0x6A6A70)

    /// Plan phases by type (base, build, peak, taper), from the station ramp.
    public static func phase(_ type: String) -> Color {
        switch type.lowercased() {
        case "base": stations[0]
        case "build": accent
        case "peak": stations[4]
        default: stations[7]
        }
    }

    /// Splash and app icon only: 160° deep blue to teal.
    public static let brandGradient = LinearGradient(
        stops: [
            .init(color: Color(hex: 0x0A4FB8), location: 0),
            .init(color: Color(hex: 0x0A66D8), location: 0.4),
            .init(color: Color(hex: 0x0B8478), location: 1),
        ],
        startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1)
    )

    /// The hero fill as a gradient-typed value, for places that took the old
    /// card gradient. Solid electric blue.
    public static let cardGradient = LinearGradient(colors: [hero, hero], startPoint: .top, endPoint: .bottom)
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }

    /// A color that follows light and dark mode.
    init(light: UInt32, dark: UInt32) {
        #if os(watchOS)
        // The Watch is always dark.
        self.init(hex: dark)
        #elseif canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
        #elseif canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light)
        })
        #else
        self.init(hex: light)
        #endif
    }
}

#if canImport(UIKit) && !os(watchOS)
private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
#elseif canImport(AppKit)
private extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
#endif

/// Type scale: SF Pro on text styles, so everything follows Dynamic Type.
/// Six sizes: 40, 28, 20, 16, 15, 13. Regular is the default, semibold is for
/// names, titles and buttons, bold only for the screen title. No wide type.
public enum Typo {
    /// 28 bold: the screen's title. The only bold text in the app.
    public static let largeTitle = Font.title.bold()
    /// 20 semibold: session names, card and section titles.
    public static let title = Font.title3.weight(.semibold)
    /// 16 semibold: exercise names, row titles, buttons.
    public static let headline = Font.callout.weight(.semibold)
    /// 16: coach notes, how-to, the unit beside the big number.
    public static let body = Font.callout
    /// 15: exercise numbers, row details, the line above a screen title.
    public static let subhead = Font.subheadline
    /// 15 semibold: small buttons and names in compact rows. Not for sentences.
    public static let subheadStrong = Font.subheadline.weight(.semibold)
    /// 13: labels, chips, week letters, timestamps. The smallest size.
    public static let caption = Font.footnote

    // Numbers use the same styles as words, at the standard width, with
    // `.monospacedDigit()`. Two sizes are for numbers alone: `HeroNumber`
    // (40 semibold, one per screen) and this one.
    /// 28 semibold: a number inside a ring or a tile.
    public static let numberLarge = Font.title.weight(.semibold)
}

/// Spacing on a 4-point grid, corner radii that nest (inner = outer − padding).
public enum Metrics {
    // Spacing
    public static let space1: CGFloat = 4
    public static let space2: CGFloat = 8
    public static let space3: CGFloat = 12
    public static let space4: CGFloat = 16
    public static let space5: CGFloat = 20
    public static let space6: CGFloat = 24
    public static let space8: CGFloat = 32
    public static let space10: CGFloat = 40
    /// Screen side margin.
    public static let gutter: CGFloat = 16
    /// Card padding.
    public static let cardPadding: CGFloat = 12
    /// Between cards in a section.
    public static let cardSpacing: CGFloat = 12
    /// Between sections.
    public static let sectionSpacing: CGFloat = 24
    /// Between rows (rows are small cards).
    public static let rowSpacing: CGFloat = 8

    // Radii (continuous corners)
    /// Every top-level card. Inside it, with 12 padding, children use `tileRadius`.
    public static let cardRadius: CGFloat = 22
    /// List rows. With 8 inset, their icon well uses `iconRadius`.
    public static let rowRadius: CGFloat = 16
    /// Tiles inside a card.
    public static let tileRadius: CGFloat = 10
    /// Icon wells inside rows.
    public static let iconRadius: CGFloat = 9

    // Sizes
    public static let buttonHeight: CGFloat = 44
    public static let smallButtonHeight: CGFloat = 36
    public static let chipHeight: CGFloat = 28
    public static let iconTile: CGFloat = 34
    /// A moving figure on an exercise row.
    public static let figure: CGFloat = 48
    /// The figure on the live workout screen.
    public static let figureLarge: CGFloat = 104
    /// Back, Pause and Next in a workout: big enough for tired hands.
    public static let workoutButton: CGFloat = 56
    public static let hitTarget: CGFloat = 44
}

/// Three springs and a draw curve. Everything falls back to a 200 ms fade
/// when Reduce Motion is on (see `RiseIn`, `PopIn`, `RollingNumber`).
public enum Motion {
    /// Button presses, chips, toggles.
    public static let snappy = Animation.spring(response: 0.3, dampingFraction: 0.85)
    /// Cards rising in, sheets, layout changes.
    public static let smooth = Animation.spring(response: 0.45, dampingFraction: 0.9)
    /// Completion only: a check landing, a ring closing, a hero number settling.
    public static let bouncy = Animation.spring(response: 0.5, dampingFraction: 0.65)
    /// Rings, lines and bars drawing.
    public static let draw = Animation.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.6)
    /// Hero numbers rolling in.
    public static let roll = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.7)
    /// Timers: a linear fill over each second.
    public static let tick = Animation.linear(duration: 1)
    /// Holding Finish, while it fills.
    public static let hold = Animation.linear(duration: 0.8)
    public static let reduced = Animation.easeOut(duration: 0.2)
    /// Row stagger.
    public static let stagger: Double = 0.04
}
