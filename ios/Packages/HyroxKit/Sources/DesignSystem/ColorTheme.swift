import Foundation
import Observation

/// The app's colours, as picked in Profile > App Colors. A theme colours the
/// tabs, buttons, the live workout, the lock screen and the Watch. It never
/// changes done (green), danger (red) or the Apple Health heart.
///
/// The raw values are saved on the phone and sent to the Watch: don't rename.
public enum ColorTheme: String, CaseIterable, Identifiable, Sendable {
    case electric, ocean, blossom, lime, sunrise, graphite

    public static let standard = ColorTheme.electric
    public static let storageKey = "colorTheme"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .electric: "Electric"
        case .ocean: "Ocean"
        case .blossom: "Blossom"
        case .lime: "Lime"
        case .sunrise: "Sunrise"
        case .graphite: "Graphite"
        }
    }

    public var colors: ThemeColors {
        switch self {
        case .electric: .electric
        case .ocean: .ocean
        case .blossom: .blossom
        case .lime: .lime
        case .sunrise: .sunrise
        case .graphite: .graphite
        }
    }

    /// The theme on now. Every view that reads a colour from `Palette` or
    /// `ScreenColor` follows it by itself, because the store is observed.
    public static var current: ColorTheme { ThemeStore.shared.theme }

    /// Picks a theme and remembers it on this device.
    @MainActor
    public static func choose(_ theme: ColorTheme) {
        guard theme != current else { return }
        ThemeStore.shared.theme = theme
        UserDefaults.standard.set(theme.rawValue, forKey: storageKey)
    }

    /// Follows the iPhone's choice, on the Watch and the lock screen. A theme
    /// this version doesn't know leaves the colours as they are.
    @MainActor
    public static func follow(_ rawValue: String?) {
        if let theme = rawValue.flatMap(ColorTheme.init(rawValue:)) { choose(theme) }
    }
}

/// Written on the main actor only, through `ColorTheme.choose`.
@Observable
final class ThemeStore: @unchecked Sendable {
    static let shared = ThemeStore()
    fileprivate(set) var theme: ColorTheme

    private init() {
        theme = UserDefaults.standard.string(forKey: ColorTheme.storageKey).flatMap(ColorTheme.init(rawValue:)) ?? .standard
    }
}

/// Every colour a theme sets.
public struct ThemeColors: Sendable {
    /// The live workout, sheets, sign-up and everything without a tab.
    public let main: ScreenColor
    public let today, plan, progress, friends: ScreenColor
    /// Behind the blend that rises on the live workout.
    let heroDeep: UInt32
    /// Fills the Finish button while it is held.
    let heroRise: UInt32
    /// Units and details on the workout. Nil: as strong as the rest.
    let onHeroSecondary: UInt32?
    /// The kit a figure uses on the workout's blend.
    let figureKit: UInt32
    /// Words in the Dynamic Island, which is always black.
    let island: UInt32

    init(main: ScreenColor? = nil, today: ScreenColor, plan: ScreenColor, progress: ScreenColor, friends: ScreenColor,
         heroDeep: UInt32, heroRise: UInt32, onHeroSecondary: UInt32? = nil, figureKit: UInt32, island: UInt32) {
        self.main = main ?? today
        self.today = today
        self.plan = plan
        self.progress = progress
        self.friends = friends
        self.heroDeep = heroDeep
        self.heroRise = heroRise
        self.onHeroSecondary = onHeroSecondary
        self.figureKit = figureKit
        self.island = island
    }

    /// Blue to violet leads, and each tab has its own colour. The default.
    static let electric = ThemeColors(
        today: ScreenColor(0x2F3CF4, 0x8B3DF5, accent: (0x2F3CF4, 0x5262FF), text: (0x2430DB, 0x8E99FF), tint: (0xE8EAFF, 0x171C52), isDeep: true),
        plan: ScreenColor(0x3FC8FF, 0x7F9BFF, accent: (0x1E86DC, 0x7CC8FF), text: (0x0A5FB0, 0x7CC8FF), tint: (0xE9F4FF, 0x192833)),
        progress: ScreenColor(0x3FE0B0, 0xC5F25A, accent: (0x12A678, 0x5CF0C0), text: (0x0B7A57, 0x5CF0C0), tint: (0xDCF9EE, 0x0F3A2C)),
        friends: ScreenColor(0xFF7AB8, 0xB98BFF, accent: (0xE264C4, 0xFFA0DC), text: (0xB0308F, 0xFFA0DC), tint: (0xFDE6F6, 0x3D1A34)),
        heroDeep: 0x1F2BD1, heroRise: 0x4452F5, onHeroSecondary: 0xD0D4FD, figureKit: 0x141A7A, island: 0xAAB0FF)

    /// Blues and aquas.
    static let ocean = ThemeColors(
        today: ScreenColor(0x0B4DFF, 0x007F92, accent: (0x0B47E0, 0x2B6BFF), text: (0x0B47E0, 0x7FB0FF), tint: (0xDCEAF7, 0x192333), isDeep: true),
        plan: ScreenColor(0x5CD6FF, 0x8FB8FF, accent: (0x1A8AD6, 0x8AD4FF), text: (0x0B62A3, 0x8AD4FF), tint: (0xECF7FF, 0x1C2A33)),
        progress: ScreenColor(0x3EE6D0, 0x9AF0B8, accent: (0x0E9C8A, 0x5FEBD8), text: (0x0B7265, 0x5FEBD8), tint: (0xEAFCF7, 0x132F2B)),
        friends: ScreenColor(0xA5B4FF, 0x7FE0F5, accent: (0x6470E0, 0xB4C0FF), text: (0x4450C8, 0xB4C0FF), tint: (0xF0F8FE, 0x242633)),
        heroDeep: 0x0636C4, heroRise: 0x0B4DFF, figureKit: 0x032A7A, island: 0x8CC4FF)

    /// Pinks, violet and peach.
    static let blossom = ThemeColors(
        today: ScreenColor(0xDB1479, 0x9B35E8, accent: (0xC01870, 0xD62B7B), text: (0xC01870, 0xFF8FC4), tint: (0xF5E0F4, 0x331D27), isDeep: true),
        plan: ScreenColor(0xC9A0FF, 0xFF9ED2, accent: (0x9A5CE0, 0xD3B0FF), text: (0x7A3BC8, 0xD3B0FF), tint: (0xFBF2FC, 0x2A2333)),
        progress: ScreenColor(0xFFB59A, 0xFF8AB8, accent: (0xE0557A, 0xFFAEA6), text: (0xB32A55, 0xFFAEA6), tint: (0xFFF2F3, 0x332321)),
        friends: ScreenColor(0xFF8DC0, 0xFFC0D9, accent: (0xDB3D8F, 0xFFA3CC), text: (0xB8176C, 0xFFA3CC), tint: (0xFFF3F8, 0x332129)),
        heroDeep: 0xA80D5C, heroRise: 0xDB1479, figureKit: 0x5C0A3A, island: 0xFF9FCC)

    /// Bright greens with black words, also on the live workout.
    static let lime = ThemeColors(
        today: ScreenColor(0xC8F531, 0x45E08C, accent: (0x3C7000, 0x4A8500), text: (0x3C7000, 0xC8F531), tint: (0xEEFCE9, 0x28310A)),
        plan: ScreenColor(0x7CF0C0, 0x5FD8F0, accent: (0x0E9C86, 0x7CF0D0), text: (0x0B7060, 0x7CF0D0), tint: (0xEBFBFA, 0x19302A)),
        progress: ScreenColor(0xEDF55A, 0xA8EE4F, accent: (0x7A9400, 0xE0F25A), text: (0x566B00, 0xE0F25A), tint: (0xF8FDE7, 0x2D3012)),
        friends: ScreenColor(0x45E08C, 0x9BF0D8, accent: (0x17A065, 0x5CF09A), text: (0x0B7446, 0x5CF09A), tint: (0xEBFCF4, 0x12301F)),
        heroDeep: 0x34C878, heroRise: 0xC8F531, figureKit: 0x1F6B3C, island: 0xC8F531)

    /// No colour.
    static let graphite: ThemeColors = {
        let grey = ScreenColor(0x2B2E36, 0x636877, accent: (0x3C404B, 0x6B7080), text: (0x1D1D1F, 0xF5F5F7), tint: (0xE5E6E7, 0x313131), isDeep: true)
        return ThemeColors(today: grey, plan: grey, progress: grey, friends: grey,
                           heroDeep: 0x1C1E24, heroRise: 0x2B2E36, figureKit: 0x0E0F12, island: 0xD5D8E0)
    }()

    /// The app's first colours: orange Today, and electric blue for Plan and
    /// everything without a tab.
    static let sunrise = ThemeColors(
        main: electric.main,
        today: ScreenColor(0xFF9A3D, 0xFF5F7E, accent: (0xF0603F, 0xFF7A5C), text: (0x1D1D1F, 0xFF9A80), amount: (0xBF3A1C, 0xFF9A80), tint: (0xFFE7DC, 0x401F16)),
        plan: electric.main,
        progress: ScreenColor(0x3FE0B0, 0xC5F25A, accent: (0x12A678, 0x5CF0C0), text: (0x1D1D1F, 0x5CF0C0), amount: (0x0B7A57, 0x5CF0C0), tint: (0xDCF9EE, 0x0F3A2C)),
        friends: ScreenColor(0xFF7AB8, 0xB98BFF, accent: (0xE264C4, 0xFFA0DC), text: (0x1D1D1F, 0xFFA0DC), amount: (0xB0308F, 0xFFA0DC), tint: (0xFDE6F6, 0x3D1A34)),
        heroDeep: 0x1F2BD1, heroRise: 0x4452F5, onHeroSecondary: 0xD0D4FD, figureKit: 0x141A7A, island: 0xAAB0FF)
}
