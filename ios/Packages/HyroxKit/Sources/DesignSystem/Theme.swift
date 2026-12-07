import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Colors from the V4 screens ("cool colors, playful"): a calm blue-grey
/// ground, one blue accent for actions, teal and green as partners, and a
/// blue-to-green ramp for the eight Hyrox stations. Every token has a light
/// and a dark value (design/v4/design-spec.md).
public enum Palette {
    // Ground and text
    public static let background = Color(light: 0xF5F7FB, dark: 0x000000)
    public static let card = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    public static let textPrimary = Color(light: 0x1D1D1F, dark: 0xF5F5F7)
    public static let textSecondary = Color(light: 0x6E6E73, dark: 0x98989D)
    /// Capsules, ring tracks, inactive bars.
    public static let fill = Color(light: 0xE8ECF2, dark: 0x2C2C2E)
    public static let separator = Color(light: 0xD1D1D6, dark: 0x38383A)

    // Accent (blue)
    public static let accent = Color(light: 0x0A66D8, dark: 0x4C9AFF)
    /// Label on an accent-filled button.
    public static let onAccent = Color(light: 0xFFFFFF, dark: 0x000000)
    /// Links and text buttons.
    public static let accentText = Color(light: 0x0A5BC4, dark: 0x6AAEFF)
    public static let blueTint = Color(light: 0xE6F0FD, dark: 0x0F2A4D)

    // Teal (strength, secondary buttons)
    public static let teal = Color(light: 0x0B8478, dark: 0x4FD8C8)
    public static let tealText = Color(light: 0x0B6F65, dark: 0x4FD8C8)
    public static let tealTint = Color(light: 0xE0F5F2, dark: 0x0B3833)

    // Green (done and on pace only)
    public static let green = Color(light: 0x248A3D, dark: 0x30D158)
    public static let greenText = Color(light: 0x1E7A36, dark: 0x30D158)
    public static let greenTint = Color(light: 0xE3F5E8, dark: 0x0F3319)

    // Hyrox sim / stations sessions
    public static let sim = Color(light: 0x3D5BD9, dark: 0x8DA2FF)
    public static let simTint = Color(light: 0xE8EEFF, dark: 0x1A2250)

    // Recovery sessions
    public static let recovery = Color(light: 0x0E8FC9, dark: 0x5CC8F5)
    public static let recoveryTint = Color(light: 0xE0F2FA, dark: 0x0B2E3D)

    // Rest days
    public static let rest = Color(light: 0x8E8E93, dark: 0x98989D)
    public static let restTint = Color(light: 0xF2F2F7, dark: 0x2C2C2E)

    /// "Behind" stations and errors only.
    public static let warning = Color(light: 0xB4261A, dark: 0xFF6961)
    public static let warningBorder = Color(light: 0xF5C9C4, dark: 0x5C1F1A)

    /// One color per station, in race order: SkiErg, sled push, sled pull,
    /// burpee broad jumps, row, farmers carry, sandbag lunges, wall balls.
    /// Dark mode uses brighter steps so the ramp reads on black cards.
    public static let stations: [Color] = zip(
        [0x1E6FE0, 0x1688D8, 0x0E9FCB, 0x0BA8B5, 0x0FAE9C, 0x1AAF82, 0x26AC68, 0x2F9E4F],
        [0x4C9AFF, 0x3FAEF0, 0x38C0E0, 0x3CCBCB, 0x42D3B4, 0x4AD89C, 0x55DA82, 0x5EDA6A]
    ).map { Color(light: UInt32($0.0), dark: UInt32($0.1)) }

    /// Plan phases by type (base, build, peak, taper).
    public static func phase(_ type: String) -> Color {
        switch type.lowercased() {
        case "base": Color(hex: 0x7FB2F0)
        case "build": Color(hex: 0x0A66D8)
        case "peak": Color(hex: 0x0FAE9C)
        default: Color(hex: 0x2F9E4F)
        }
    }

    /// Splash, today's session header, plan ready: 160° deep blue to teal.
    public static let brandGradient = LinearGradient(
        stops: [
            .init(color: Color(hex: 0x0A4FB8), location: 0),
            .init(color: Color(hex: 0x0A66D8), location: 0.4),
            .init(color: Color(hex: 0x0FA89A), location: 1),
        ],
        startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1)
    )

    /// Cards (today's session): 135° blue to teal, a deeper shade in dark
    /// mode so the card doesn't glare against black.
    public static let cardGradient = LinearGradient(
        stops: [
            .init(color: Color(light: 0x0A66D8, dark: 0x0A4FB8), location: 0),
            .init(color: Color(light: 0x0E8FC9, dark: 0x0A78B0), location: 0.6),
            .init(color: Color(light: 0x0FA89A, dark: 0x0B8A7E), location: 1),
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    /// Secondary text on a gradient.
    public static let onGradientSecondary = Color.white.opacity(0.85)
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
        #if canImport(UIKit)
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

#if canImport(UIKit)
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
/// Nothing is smaller than 11 pt at the default size.
public enum Typo {
    /// 34 pt, screen titles.
    public static let largeTitle = Font.system(.largeTitle, weight: .heavy)
    /// 28 pt.
    public static let title = Font.system(.title, weight: .heavy)
    /// 22 pt, card titles.
    public static let title2 = Font.system(.title2, weight: .bold)
    /// 20 pt, section headers.
    public static let title3 = Font.system(.title3, weight: .bold)
    /// 17 pt semibold.
    public static let headline = Font.headline
    /// 17 pt.
    public static let body = Font.body
    /// 15 pt.
    public static let subhead = Font.subheadline
    /// 13 pt.
    public static let caption = Font.footnote
    /// 12 pt.
    public static let caption2 = Font.caption
    /// 11 pt bold labels.
    public static let micro = Font.system(.caption2, weight: .bold)
}

public enum Metrics {
    public static let gutter: CGFloat = 16
    public static let cardRadius: CGFloat = 24
    public static let rowRadius: CGFloat = 18
    public static let rowSpacing: CGFloat = 6
    public static let buttonHeight: CGFloat = 52
    public static let iconTile: CGFloat = 40
}

/// Timings from the V4 motion spec. Everything falls back to a 200 ms fade
/// when Reduce Motion is on (see `RiseIn` and `PopIn`).
public enum Motion {
    /// Tiles, badges and pills: a pop with a slight overshoot.
    public static let pop = Animation.spring(response: 0.36, dampingFraction: 0.7)
    /// Rows and cards rising into place.
    public static let rise = Animation.easeOut(duration: 0.32)
    /// Setup steps, intro pages.
    public static let slide = Animation.easeOut(duration: 0.28)
    /// Ring and line drawing.
    public static let draw = Animation.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.6)
    public static let reduced = Animation.easeOut(duration: 0.2)
}
