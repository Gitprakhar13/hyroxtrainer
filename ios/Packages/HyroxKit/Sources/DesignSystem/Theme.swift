import SwiftUI

/// Colors from the V2 screens: a deep navy ground, a confident orange for
/// primary actions, and one color per kind of training.
public enum Palette {
    public static let ink = Color(hex: 0x0F1222)
    public static let inkSoft = Color(hex: 0x2A2D3E)
    public static let textSecondary = Color(hex: 0x5A5F73)
    public static let textOnDarkSecondary = Color(hex: 0xC7CAD9)
    public static let line = Color(hex: 0xD5D7E2)
    public static let surface = Color.white
    public static let surfaceMuted = Color(hex: 0xF0F1F5)
    public static let groundLight = Color(hex: 0xF5F6FA)

    public static let orange = Color(hex: 0xFF5A1F)
    public static let orangeDeep = Color(hex: 0xB83A0C)
    public static let orangeTint = Color(hex: 0xFFEDE4)
    public static let blue = Color(hex: 0x2456D6)
    public static let blueBright = Color(hex: 0x5B8CFF)
    public static let blueTint = Color(hex: 0xE8EFFF)
    public static let purple = Color(hex: 0x5B3DF0)
    public static let purpleBright = Color(hex: 0xA68CFF)
    public static let purpleTint = Color(hex: 0xEFEBFF)
    public static let teal = Color(hex: 0x0B8478)
    public static let tealBright = Color(hex: 0x3DD6C6)
    public static let tealTint = Color(hex: 0xE2F6F3)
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
}

/// Type scale. SF Pro (the system font) with heavy display weights.
public enum Typo {
    public static let display = Font.system(size: 40, weight: .black)
    public static let title = Font.system(size: 28, weight: .black)
    public static let headline = Font.system(size: 17, weight: .bold)
    public static let body = Font.system(size: 15, weight: .regular)
    public static let caption = Font.system(size: 13, weight: .medium)
    public static let micro = Font.system(size: 11, weight: .bold)
}

public enum Metrics {
    public static let gutter: CGFloat = 16
    public static let cardRadius: CGFloat = 22
    public static let buttonRadius: CGFloat = 16
    public static let buttonHeight: CGFloat = 54
}
