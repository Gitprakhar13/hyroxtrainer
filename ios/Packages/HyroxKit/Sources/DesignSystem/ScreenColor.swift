import SwiftUI

/// The colour of a screen, from the theme the person picked (`ColorTheme`).
/// Each tab has its own: a blend of two colours from left to right fills the
/// top, edge to edge, and marks what you tap and today on the page below. The
/// rest of the page is ink and grey.
public struct ScreenColor: Sendable {
    /// One colour for light mode and one for dark.
    typealias Pair = (light: UInt32, dark: UInt32)

    static let ink: UInt32 = 0x111114
    let blend: (leading: UInt32, trailing: UInt32)
    let accentPair, textPair, amountPair, tintPair: Pair
    /// White words on it, not ink.
    public let isDeep: Bool

    init(_ leading: UInt32, _ trailing: UInt32, accent: Pair, text: Pair, amount: Pair? = nil, tint: Pair, isDeep: Bool = false) {
        blend = (leading, trailing)
        accentPair = accent
        textPair = text
        amountPair = amount ?? text
        tintPair = tint
        self.isDeep = isDeep
    }

    /// Words, icons and bars on `top` (4.5:1 or more).
    public var onTop: Color { isDeep ? .white : Color(hex: Self.ink) }
    /// Bars, rings and dots on the page.
    public var accent: Color { Color(light: accentPair.light, dark: accentPair.dark) }
    /// Words on the page (4.5:1 or more).
    public var text: Color { Color(light: textPair.light, dark: textPair.dark) }
    /// How much to do, on an exercise row (4.5:1 or more). Coloured, so it
    /// can't be taken for the name above it.
    public var amount: Color { Color(light: amountPair.light, dark: amountPair.dark) }
    /// Behind a secondary button or a selected choice.
    public var tint: Color { Color(light: tintPair.light, dark: tintPair.dark) }

    /// The top, buttons and today's icon. The same in light and dark. It runs
    /// straight across, so the strip behind the clock always matches.
    public var top: LinearGradient {
        LinearGradient(colors: [Color(hex: blend.leading), Color(hex: blend.trailing)], startPoint: .leading, endPoint: .trailing)
    }

    /// A quiet fill on `top`: days not chosen, bar tracks. Darker, never
    /// lighter, so words on it stay readable.
    public var onTopFill: Color { isDeep ? .black.opacity(0.18) : onTop.opacity(0.12) }

    /// Words on a button filled with `onTop`.
    public var onTopLabel: Color { isDeep ? Color(hex: blend.leading) : .white }

    /// The live workout, sheets, sign-up and everything without a tab.
    public static var main: ScreenColor { ColorTheme.current.colors.main }
    public static var today: ScreenColor { ColorTheme.current.colors.today }
    public static var plan: ScreenColor { ColorTheme.current.colors.plan }
    public static var progress: ScreenColor { ColorTheme.current.colors.progress }
    public static var friends: ScreenColor { ColorTheme.current.colors.friends }
    public static var profile: ScreenColor { plan }
}

private struct ScreenColorKey: EnvironmentKey {
    static var defaultValue: ScreenColor { .main }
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
