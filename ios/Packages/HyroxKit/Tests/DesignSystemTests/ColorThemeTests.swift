import XCTest
@testable import DesignSystem

final class ColorThemeTests: XCTestCase {
    func testStoredValuesStayStable() {
        // Saved on the phone and sent to the Watch; renaming one would reset people's choice.
        XCTAssertEqual(ColorTheme.allCases.map(\.rawValue), ["electric", "ocean", "blossom", "lime", "sunrise", "graphite"])
        XCTAssertEqual(ColorTheme.standard, .electric)
    }

    @MainActor
    func testAnUnknownThemeChangesNothing() {
        let before = ColorTheme.current
        defer { ColorTheme.choose(before) }
        ColorTheme.follow("blossom")
        XCTAssertEqual(ColorTheme.current, .blossom)
        ColorTheme.follow("fromANewerApp")
        ColorTheme.follow(nil)
        XCTAssertEqual(ColorTheme.current, .blossom)
    }

    /// Words 4.5:1 and bars 3:1, in light and dark, at both ends of a blend.
    func testEveryThemeCanBeRead() {
        let white: UInt32 = 0xFFFFFF, black: UInt32 = 0
        for theme in ColorTheme.allCases {
            let c = theme.colors
            for (name, s) in [("main", c.main), ("today", c.today), ("plan", c.plan), ("progress", c.progress), ("friends", c.friends)] {
                let on = s.isDeep ? white : ScreenColor.ink
                let what = "\(theme.rawValue) \(name)"
                check(on, s.blend.leading, 4.5, "\(what): words on the start of the blend")
                check(on, s.blend.trailing, 4.5, "\(what): words on the end of the blend")
                for (words, kind) in [(s.textPair, "text"), (s.amountPair, "amount")] {
                    check(words.light, white, 4.5, "\(what): \(kind), light")
                    check(words.dark, black, 4.5, "\(what): \(kind), dark")
                }
                check(s.textPair.light, s.tintPair.light, 4.5, "\(what): text on tint, light")
                check(s.textPair.dark, s.tintPair.dark, 4.5, "\(what): text on tint, dark")
                check(s.accentPair.light, white, 3, "\(what): accent, light")
                check(s.accentPair.dark, black, 3, "\(what): accent, dark")
            }
            // White pills and ticks sit on the main accent.
            check(white, c.main.accentPair.light, 4.5, "\(theme.rawValue): white on accent, light")
            check(white, c.main.accentPair.dark, 4.5, "\(theme.rawValue): white on accent, dark")
            let onHero = c.main.isDeep ? white : ScreenColor.ink
            check(onHero, c.heroDeep, 4.5, "\(theme.rawValue): words on the workout")
            check(c.onHeroSecondary ?? onHero, c.main.blend.leading, 4.5, "\(theme.rawValue): details on the workout")
            check(c.island, black, 4.5, "\(theme.rawValue): the Dynamic Island")
        }
    }

    private func check(_ a: UInt32, _ b: UInt32, _ least: Double, _ what: String, line: UInt = #line) {
        let (x, y) = (luminance(a), luminance(b))
        let ratio = (max(x, y) + 0.05) / (min(x, y) + 0.05)
        XCTAssertGreaterThanOrEqual(ratio, least, what, line: line)
    }

    private func luminance(_ hex: UInt32) -> Double {
        let c = [16, 8, 0].map { shift -> Double in
            let v = Double((hex >> UInt32(shift)) & 0xFF) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    }
}
