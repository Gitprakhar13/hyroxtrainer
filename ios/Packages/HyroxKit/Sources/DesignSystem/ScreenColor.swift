import SwiftUI

/// The colour of a screen (Sunrise blends). Each tab has its own: a blend of
/// two colours from left to right fills the top, edge to edge, and marks what
/// you tap and today on the page below. The rest of the page is ink and grey.
public struct ScreenColor: Sendable {
    private let leading: Color
    private let trailing: Color
    /// Words, icons and bars on `top` (4.5:1 or more).
    public let onTop: Color
    /// Bars, rings and dots on the page.
    public let accent: Color
    /// Words and checks on the page (4.5:1 or more).
    public let text: Color
    /// How much to do, on an exercise row (4.5:1 or more). Always coloured,
    /// so it can't be taken for the name above it.
    public let amount: Color
    /// Behind a secondary button or a selected choice.
    public let tint: Color
    /// White words on it, not ink.
    public let isDeep: Bool

    private init(_ leading: UInt32, _ trailing: UInt32, accent: Color, text: Color, amount: Color, tint: Color, isDeep: Bool = false) {
        self.leading = Color(hex: leading)
        self.trailing = Color(hex: trailing)
        self.accent = accent
        self.text = text
        self.amount = amount
        self.tint = tint
        self.isDeep = isDeep
        onTop = isDeep ? .white : Color(hex: 0x111114)
    }

    /// The top, buttons and today's icon. The same in light and dark. It runs
    /// straight across, so the strip behind the clock always matches.
    public var top: LinearGradient {
        LinearGradient(colors: [leading, trailing], startPoint: .leading, endPoint: .trailing)
    }

    /// A quiet fill on `top`: days not chosen, bar tracks. Darker, never
    /// lighter, so words on it stay readable.
    public var onTopFill: Color { isDeep ? .black.opacity(0.18) : onTop.opacity(0.12) }

    /// Words on a button filled with `onTop`.
    public var onTopLabel: Color { isDeep ? leading : .white }

    /// Blue to violet: Plan, Profile, sign-up and everything without a tab.
    public static let blue = ScreenColor(0x2F3CF4, 0x8B3DF5, accent: Palette.accent, text: Palette.accentText,
                                         amount: Palette.accentText, tint: Palette.blueTint, isDeep: true)
    /// Orange to coral.
    public static let today = ScreenColor(0xFF9A3D, 0xFF5F7E, accent: Color(light: 0xF0603F, dark: 0xFF7A5C),
                                          text: Color(light: 0x1D1D1F, dark: 0xFF9A80),
                                          amount: Color(light: 0xBF3A1C, dark: 0xFF9A80), tint: Color(light: 0xFFE7DC, dark: 0x401F16))
    /// Mint to lime.
    public static let progress = ScreenColor(0x3FE0B0, 0xC5F25A, accent: Color(light: 0x12A678, dark: 0x5CF0C0),
                                             text: Color(light: 0x1D1D1F, dark: 0x5CF0C0),
                                          amount: Color(light: 0x0B7A57, dark: 0x5CF0C0), tint: Color(light: 0xDCF9EE, dark: 0x0F3A2C))
    /// Pink to lilac.
    public static let friends = ScreenColor(0xFF7AB8, 0xB98BFF, accent: Color(light: 0xE264C4, dark: 0xFFA0DC),
                                            text: Color(light: 0x1D1D1F, dark: 0xFFA0DC),
                                          amount: Color(light: 0xB0308F, dark: 0xFFA0DC), tint: Color(light: 0xFDE6F6, dark: 0x3D1A34))
    public static let plan = blue
    public static let profile = blue
}

private struct ScreenColorKey: EnvironmentKey {
    static let defaultValue = ScreenColor.blue
}

public extension EnvironmentValues {
    /// The colour of the tab this view is on. Buttons follow it.
    var screenColor: ScreenColor {
        get { self[ScreenColorKey.self] }
        set { self[ScreenColorKey.self] = newValue }
    }
}

public extension View {
    /// Gives a screen its colour.
    func screenColor(_ color: ScreenColor) -> some View {
        environment(\.screenColor, color).tint(color.text)
    }

    /// The block of colour a screen opens with: edge to edge, and up behind
    /// the clock when the page is pulled down.
    func colorTop(_ color: ScreenColor) -> some View {
        padding(.horizontal, Metrics.gutter)
            .padding(.bottom, Metrics.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(color.onTop)
            .background { color.top.padding(.top, -1000) }
    }
}
