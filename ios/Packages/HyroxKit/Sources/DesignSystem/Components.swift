import HyroxCore
import SwiftUI

// MARK: - Cards

/// A group of content on the page itself: no box, no shadow, only space
/// around it. `background` is for a warning that must stand out.
public struct Card<Content: View>: View {
    private let background: Color?
    private let content: Content

    public init(background: Color? = nil, @ViewBuilder content: () -> Content) {
        self.background = background
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(background == nil ? 0 : Metrics.cardPadding)
            .background(background ?? .clear, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

/// A block in the screen's colour, for a moment inside a sheet (invite sent).
/// A tab has its colour in the top instead (`colorTop`).
public struct HeroCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content
    @Environment(\.screenColor) private var screen

    public init(padding: CGFloat = Metrics.space4, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .foregroundStyle(screen.onTop)
            .tint(screen.onTop)
            .background(screen.top, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

/// Translucent capsule tag on a hero card ("Week 3 · Build").
public struct HeroChip: View {
    private let text: String
    private let symbol: String?
    @Environment(\.screenColor) private var screen

    public init(_ text: String, symbol: String? = nil) {
        self.text = text
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text)
        }
        .font(Typo.caption)
        .padding(.horizontal, 12)
        .frame(minHeight: 30)
        .foregroundStyle(screen.onTop)
        .background(screen.onTopFill, in: Capsule())
    }
}

struct CardShadow: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .shadow(color: Color(hex: 0x102850, opacity: scheme == .dark ? 0 : 0.04), radius: 1, y: 1)
            .shadow(color: Color(hex: 0x102850, opacity: scheme == .dark ? 0 : 0.06), radius: 10, y: 6)
    }
}

public extension View {
    /// The card shadow (light mode only; dark mode relies on surface contrast).
    func cardShadow() -> some View { modifier(CardShadow()) }

    /// Tile background inside a card: `surface2`, 12 pt continuous corners.
    func tileBackground(_ background: Color = Palette.surface2) -> some View {
        self.background(background, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
    }
}

// MARK: - Numbers

/// A number that rolls into place digit by digit, like an odometer, the
/// first time it appears and whenever it changes. Takes any text: digits roll,
/// everything else stays put ("1:25:00", "3 of 5", "6:10").
public struct RollingNumber: View {
    private let text: String
    private let font: Font
    private let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: String

    public init(_ text: String, font: Font = Typo.numberLarge, delay: Double = 0) {
        self.text = text
        self.font = font
        self.delay = delay
        _shown = State(initialValue: Self.zeroed(text))
    }

    public var body: some View {
        Text(reduceMotion ? text : shown)
            .font(font)
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: false))
            .accessibilityLabel(text)
            .onAppear { roll(to: text, delay: delay) }
            .onChange(of: text) { _, new in roll(to: new, delay: 0) }
    }

    private func roll(to value: String, delay: Double) {
        guard !reduceMotion else { shown = value; return }
        withAnimation(Motion.roll.delay(delay)) { shown = value }
    }

    /// Digits become 0 so they can roll up to the real value.
    static func zeroed(_ text: String) -> String {
        String(text.map { $0.isNumber ? "0" : $0 })
    }
}

/// The one big number on a screen: 40 pt semibold at the standard width,
/// scaling with Dynamic Type, rolling in.
public struct HeroNumber: View {
    private let text: String
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 40

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        RollingNumber(text, font: .system(size: size, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .kerning(-0.5)
    }
}

/// A number in the colour of what it measures with a plain-word unit under it
/// (Apple Fitness style). `large` for tiles, otherwise inline in rows.
public struct Metric: View {
    private let value: String
    private let unit: String
    private let color: Color
    private let large: Bool
    private let rolling: Bool

    public init(_ value: String, unit: String, color: Color = Palette.textPrimary, large: Bool = false, rolling: Bool = false) {
        self.value = value
        self.unit = unit
        self.color = color
        self.large = large
        self.rolling = rolling
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if rolling {
                    RollingNumber(value, font: large ? Typo.numberLarge : Typo.title)
                } else {
                    Text(value).font(large ? Typo.numberLarge : Typo.title).monospacedDigit()
                }
            }
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(unit)
                .font(Typo.caption)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A metric in a `surface2` tile with a small title above it.
public struct MetricTile: View {
    private let title: String
    private let value: String
    private let unit: String
    private let color: Color

    public init(_ title: String, value: String, unit: String, color: Color) {
        self.title = title
        self.value = value
        self.unit = unit
        self.color = color
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            Metric(value, unit: unit, color: color, large: true, rolling: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Metrics.space3)
        .tileBackground()
    }
}

// MARK: - Icon tiles and pills

/// An icon on a small tile: ink on grey, so the colour stays in the top of
/// the screen. Pass a `color` only for a warning or for Apple Health.
public struct IconTile: View {
    private enum Icon {
        case glyph(Glyph)
        case symbol(String)
    }

    private let icon: Icon
    private let fill: AnyShapeStyle?
    private let ink: Color
    private let size: CGFloat
    private let quiet: Bool

    /// A training icon. `quiet` is a grey icon with no tile, for rest days.
    public init(_ glyph: Glyph, size: CGFloat = Metrics.iconTile, quiet: Bool = false) {
        icon = .glyph(glyph)
        fill = nil
        ink = Palette.textPrimary
        self.size = size
        self.quiet = quiet
    }

    /// Anything that isn't training: a bell, a heart, a check.
    public init(symbol: String, color: Color? = nil, size: CGFloat = Metrics.iconTile, quiet: Bool = false) {
        icon = .symbol(symbol)
        fill = color.map { AnyShapeStyle($0) }
        ink = color == nil ? Palette.textPrimary : .white
        self.size = size
        self.quiet = quiet
    }

    /// Today's training, in the colour of the screen.
    public init(_ glyph: Glyph, on screen: ScreenColor, size: CGFloat = Metrics.iconTile) {
        icon = .glyph(glyph)
        fill = AnyShapeStyle(screen.top)
        ink = screen.onTop
        self.size = size
        quiet = false
    }

    public var body: some View {
        Group {
            switch icon {
            case .glyph(let glyph): GlyphView(glyph, size: size * 0.7)
            case .symbol(let symbol):
                Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)) // fixed art: scales with the tile
            }
        }
        .foregroundStyle(quiet ? Palette.rest : ink)
        .frame(width: size, height: size)
        .background(quiet ? AnyShapeStyle(.clear) : fill ?? AnyShapeStyle(Palette.fill),
                    in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)) // fixed art: scales with the tile
        .accessibilityHidden(true)
    }
}

/// The icon for a day's training. Today's takes the screen's colour, a done
/// day is a check, a rest day a grey moon.
public struct KindBadge: View {
    private let kind: TrainingKind
    private let size: CGFloat
    private let done: Bool
    private let today: Bool
    @Environment(\.screenColor) private var screen

    public init(_ kind: TrainingKind, size: CGFloat = Metrics.iconTile, done: Bool = false, today: Bool = false) {
        self.kind = kind
        self.size = size
        self.done = done
        self.today = today
    }

    public var body: some View {
        if done {
            Image(systemName: "checkmark").font(Typo.headline).foregroundStyle(Palette.successText)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else if today, kind != .rest {
            IconTile(kind.glyph, on: screen, size: size)
        } else {
            IconTile(kind.glyph, size: size, quiet: kind == .rest)
        }
    }
}

/// Small capsule tag: "Sample", "65 days to go", "Today". State pills
/// always carry an icon: `.onTrack`, `.watch`, `.behind`.
public struct Pill: View {
    public static func onTrack(_ text: String) -> Pill { Pill(text, symbol: "checkmark", foreground: Palette.successText, background: Palette.successTint) }
    /// "Worth watching": neutral with an eye, so green and red keep their weight.
    public static func watch(_ text: String) -> Pill { Pill(text, symbol: "eye", foreground: Palette.textSecondary, background: Palette.fill) }
    public static func behind(_ text: String) -> Pill { Pill(text, symbol: "exclamationmark.circle", foreground: Palette.danger, background: Palette.dangerTint) }

    private let text: String
    private let symbol: String?
    private let foreground: Color
    private let background: Color

    public init(_ text: String, symbol: String? = nil, foreground: Color = Palette.textSecondary, background: Color = Palette.fill) {
        self.text = text
        self.symbol = symbol
        self.foreground = foreground
        self.background = background
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text)
        }
        .font(Typo.caption)
        .padding(.horizontal, 12)
        .frame(minHeight: Metrics.chipHeight - 4)
        .foregroundStyle(foreground)
        .background(background, in: Capsule())
    }
}

/// Large title with a small line above it, as on every V4 tab.
public struct ScreenHeader<Trailing: View>: View {
    private let title: String
    private let eyebrow: String?
    private let trailing: Trailing

    public init(_ title: String, eyebrow: String? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.eyebrow = eyebrow
        self.trailing = trailing()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let eyebrow {
                Text(eyebrow).font(Typo.subhead).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack {
                Text(title).font(Typo.largeTitle).contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                // Level with the title; the 44-point tap area doesn't make the row taller.
                trailing.padding(.vertical, -Metrics.space2)
            }
        }
        .padding(.top, Metrics.space2)
    }
}

// MARK: - Rings

/// Plain progress ring, for weeks done and loading states.
public struct ProgressRing: View {
    private let progress: Double
    private let color: Color
    private let lineWidth: CGFloat

    public init(progress: Double, color: Color = Palette.accent, lineWidth: CGFloat = 10) {
        self.progress = min(max(progress, 0), 1)
        self.color = color
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle().stroke(Palette.fill, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityElement()
        .accessibilityValue(Text("\(Int(progress * 100)) percent"))
    }
}

/// The signature race ring: eight segments, one per station in race order.
/// A segment lights up in its station color when that station is on goal
/// pace. On appear the lit segments draw in one after another.
public struct StationRing<Center: View>: View {
    private let lit: [Bool]
    private let lineWidth: CGFloat
    /// Fraction of each eighth that is drawn (the rest is the gap).
    private let fill: Double
    private let delay: Double
    private let center: Center
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    public init(lit: [Bool], lineWidth: CGFloat = 16, fill: Double = 0.62, delay: Double = 0,
                @ViewBuilder center: () -> Center = { EmptyView() }) {
        self.lit = (0..<8).map { $0 < lit.count ? lit[$0] : false }
        self.lineWidth = lineWidth
        self.fill = fill
        self.delay = delay
        self.center = center()
    }

    public var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let start = Double(i) / 8
                let end = start + fill / 8
                Circle()
                    .trim(from: start, to: end)
                    .stroke(Palette.fill, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                if lit[i] {
                    Circle()
                        .trim(from: start, to: drawn ? end : start + 0.0001)
                        .stroke(Palette.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .animation(animation(order: litOrder(i)), value: drawn)
                }
            }
            .rotationEffect(.degrees(-90))
            .padding(lineWidth / 2)
            center
        }
        .onAppear { drawn = true }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text("\(lit.filter { $0 }.count) of 8 stations on pace"))
    }

    private func litOrder(_ i: Int) -> Int { lit.prefix(i).filter { $0 }.count }

    private func animation(order: Int) -> Animation {
        reduceMotion ? Motion.reduced : Motion.draw.delay(delay + Double(order) * 0.06)
    }
}

// MARK: - Logo

/// The mark: eight ring segments around an upward chevron (100-unit box:
/// ring radius 30, stroke 8, chevron M37 56 l13 -13 13 13).
public struct LogoMark: View {
    public enum Style { case color, white }
    private let style: Style
    private let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var segmentsShown = false
    @State private var chevronShown = false

    public init(style: Style = .color, animated: Bool = false) {
        self.style = style
        self.animated = animated
    }

    public var body: some View {
        GeometryReader { geo in
            let unit = min(geo.size.width, geo.size.height) / 100
            ZStack {
                ForEach(0..<8, id: \.self) { i in
                    let start = Double(i) / 8
                    let end = start + 12 / (2 * .pi * 30)
                    Circle()
                        .trim(from: start, to: showSegments ? end : start + 0.0001)
                        .stroke(segmentColor(i), style: StrokeStyle(lineWidth: 8 * unit, lineCap: .round))
                        .frame(width: 60 * unit, height: 60 * unit)
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? Motion.reduced : .timingCurve(0.3, 0.7, 0.2, 1, duration: 0.38).delay(0.18 + Double(i) * 0.055),
                                   value: segmentsShown)
                }
                Chevron()
                    .trim(from: 0, to: showChevron ? 1 : 0)
                    .stroke(style == .white ? Color.white : Palette.accent,
                            style: StrokeStyle(lineWidth: 8 * unit, lineCap: .round, lineJoin: .round))
                    .animation(reduceMotion ? Motion.reduced : .timingCurve(0.3, 0.7, 0.2, 1, duration: 0.36).delay(0.64),
                               value: chevronShown)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear {
            segmentsShown = true
            chevronShown = true
        }
        .accessibilityElement()
        .accessibilityLabel("HyroxTrainer logo")
    }

    private var showSegments: Bool { !animated || segmentsShown }
    private var showChevron: Bool { !animated || chevronShown }

    private func segmentColor(_ i: Int) -> Color {
        switch style {
        case .color: Palette.accent
        case .white: Color.white.opacity(0.55 + Double(i) * 0.064)
        }
    }

    private struct Chevron: Shape {
        func path(in rect: CGRect) -> Path {
            let u = min(rect.width, rect.height) / 100
            var p = Path()
            p.move(to: CGPoint(x: 37 * u, y: 56 * u))
            p.addLine(to: CGPoint(x: 50 * u, y: 43 * u))
            p.addLine(to: CGPoint(x: 63 * u, y: 56 * u))
            return p
        }
    }
}

/// The app icon look: the white mark on the brand gradient in a rounded square.
public struct LogoTile: View {
    private let size: CGFloat

    public init(size: CGFloat = 72) { self.size = size }

    public var body: some View {
        LogoMark(style: .white)
            .frame(width: size, height: size)
            .background(Palette.brandGradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

// MARK: - Buttons

/// Shared press feel: scale to 0.97 with the snappy spring.
private struct Pressable: ViewModifier {
    let pressed: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(Motion.snappy, value: pressed)
    }
}

/// Filled accent capsule for the one main action on a screen.
public struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.screenColor) private var screen

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(isEnabled ? screen.onTop : Palette.textSecondary)
            .tint(isEnabled ? screen.onTop : Palette.textSecondary) // a spinner in it
            .background(isEnabled ? AnyShapeStyle(screen.top) : AnyShapeStyle(Palette.fill), in: Capsule())
            .modifier(Pressable(pressed: configuration.isPressed))
    }
}

/// Accent-tint capsule for alternatives (Sign In, Move, Skip). `small` is
/// 40 pt tall for rows of up to three side by side.
public struct SecondaryButtonStyle: ButtonStyle {
    private let small: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.screenColor) private var screen

    public init(small: Bool = false) { self.small = small }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(small ? Typo.subheadStrong : Typo.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, small ? 12 : 20)
            .frame(maxWidth: .infinity, minHeight: small ? Metrics.smallButtonHeight : Metrics.buttonHeight)
            .foregroundStyle(screen.text)
            .background(screen.tint.opacity(isEnabled ? 1 : 0.5), in: Capsule())
            // The capsule is smaller than a fingertip; the touch area isn't.
            .contentShape(Rectangle().inset(by: small ? -(Metrics.hitTarget - Metrics.smallButtonHeight) / 2 : 0))
            .modifier(Pressable(pressed: configuration.isPressed))
    }
}

/// Outlined capsule (Continue with Google, Back).
public struct OutlineButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.card, in: Capsule())
            .overlay(Capsule().stroke(Palette.separator, lineWidth: 1))
            .modifier(Pressable(pressed: configuration.isPressed))
    }
}

/// Danger-tint capsule for destructive actions (Delete Account).
public struct DestructiveButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(Palette.danger)
            .background(Palette.dangerTint, in: Capsule())
            .modifier(Pressable(pressed: configuration.isPressed))
    }
}

/// The button on a block of colour: white on a deep one, black on a light
/// one (Next, Share, Enter 5 km Time). `secondary` is see-through (Pause).
public struct OnHeroButtonStyle: ButtonStyle {
    private let secondary: Bool
    @Environment(\.screenColor) private var screen

    public init(secondary: Bool = false) { self.secondary = secondary }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(secondary ? screen.onTop : screen.onTopLabel)
            .background(secondary ? screen.onTopFill : screen.onTop, in: Capsule())
            .modifier(Pressable(pressed: configuration.isPressed))
    }
}

public extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

public extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondary: SecondaryButtonStyle { SecondaryButtonStyle() }
    static var secondarySmall: SecondaryButtonStyle { SecondaryButtonStyle(small: true) }
}

public extension ButtonStyle where Self == OutlineButtonStyle {
    static var outline: OutlineButtonStyle { OutlineButtonStyle() }
}

public extension ButtonStyle where Self == DestructiveButtonStyle {
    static var destructive: DestructiveButtonStyle { DestructiveButtonStyle() }
}

public extension ButtonStyle where Self == OnHeroButtonStyle {
    static var onHero: OnHeroButtonStyle { OnHeroButtonStyle() }
    static var onHeroSecondary: OnHeroButtonStyle { OnHeroButtonStyle(secondary: true) }
}

// MARK: - Motion

/// Rows and cards rise 8 pt and fade in, staggered by index.
struct RiseIn: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                withAnimation(reduceMotion ? Motion.reduced : Motion.smooth.delay(delay)) { shown = true }
            }
    }
}

/// Tiles and badges pop in (snappy spring, from 0.9).
struct PopIn: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.9)
            .onAppear {
                withAnimation(reduceMotion ? Motion.reduced : Motion.snappy.delay(delay)) { shown = true }
            }
    }
}

public extension View {
    /// Rise into place. `index` staggers rows 40 ms apart after `delay`.
    func riseIn(_ index: Int = 0, delay: Double = 0) -> some View {
        modifier(RiseIn(delay: delay + Double(index) * Motion.stagger))
    }

    /// Pop into place after `delay` seconds.
    func popIn(delay: Double = 0) -> some View {
        modifier(PopIn(delay: delay))
    }

}
