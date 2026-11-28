import HyroxCore
import SwiftUI

// MARK: - Cards

/// Rounded card used for every block of content.
public struct Card<Content: View>: View {
    private let background: Color
    private let padding: CGFloat
    private let content: Content

    public init(background: Color = Palette.card, padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.background = background
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(background, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

/// Blue-to-teal card for the one thing that matters most on a screen
/// (today's session, the plan summary). White text, a soft circle in the corner.
public struct GradientCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .foregroundStyle(.white)
            .background {
                ZStack(alignment: .topTrailing) {
                    Palette.cardGradient
                    Circle().fill(.white.opacity(0.10)).frame(width: 140, height: 140).offset(x: 30, y: -30)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

// MARK: - Icon tiles and pills

/// Rounded square holding a colored SF Symbol on a tinted background.
public struct IconTile: View {
    private let symbol: String
    private let color: Color
    private let tint: Color
    private let size: CGFloat

    public init(_ symbol: String, color: Color, tint: Color, size: CGFloat = Metrics.iconTile) {
        self.symbol = symbol
        self.color = color
        self.tint = tint
        self.size = size
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(tint, in: RoundedRectangle(cornerRadius: size * 0.325, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Icon tile for a kind of training.
public struct KindBadge: View {
    private let kind: TrainingKind
    private let size: CGFloat

    public init(_ kind: TrainingKind, size: CGFloat = Metrics.iconTile) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        IconTile(kind.symbol, color: kind.color, tint: kind.tint, size: size)
    }
}

/// Small capsule tag: "Sample", "65 days to go", "Today".
public struct Pill: View {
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
            if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
            Text(text)
        }
        .font(.system(.footnote, weight: .bold))
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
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
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                if let eyebrow {
                    Text(eyebrow).font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                }
                Text(title).font(Typo.largeTitle).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            trailing.padding(.bottom, 6)
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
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
                        .stroke(Palette.stations[i], style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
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
        case .color: Palette.stations[i]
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

/// Filled capsule for the one main action on a screen.
public struct PrimaryButtonStyle: ButtonStyle {
    private let background: Color
    private let foreground: Color
    @Environment(\.isEnabled) private var isEnabled

    public init(background: Color = Palette.accent, foreground: Color = Palette.onAccent) {
        self.background = background
        self.foreground = foreground
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(foreground)
            .background(background.opacity(isEnabled ? 1 : 0.4), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

/// Teal-tinted capsule for the second choice (Sign Up).
public struct SecondaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(Palette.tealText)
            .background(Palette.tealTint, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

/// Outlined capsule (Continue with Google, Back).
public struct OutlineButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.card, in: Capsule())
            .overlay(Capsule().stroke(Palette.separator, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

/// White capsule with blue text, for actions on a gradient card.
public struct OnGradientButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(Color(hex: 0x0A5BC4))
            .background(.white, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

public extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

public extension ButtonStyle where Self == OutlineButtonStyle {
    static var outline: OutlineButtonStyle { OutlineButtonStyle() }
}

public extension ButtonStyle where Self == OnGradientButtonStyle {
    static var onGradient: OnGradientButtonStyle { OnGradientButtonStyle() }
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
                withAnimation(reduceMotion ? Motion.reduced : Motion.rise.delay(delay)) { shown = true }
            }
    }
}

/// Tiles and badges pop in with a slight overshoot.
struct PopIn: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.6)
            .onAppear {
                withAnimation(reduceMotion ? Motion.reduced : Motion.pop.delay(delay)) { shown = true }
            }
    }
}

/// A gentle 4 pt bob every 2.8 s (today's session icon).
struct Bob: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = false

    func body(content: Content) -> some View {
        content
            .offset(y: up ? -4 : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { up = true }
            }
    }
}

public extension View {
    /// Rise into place. `index` staggers rows 45 ms apart after `delay`.
    func riseIn(_ index: Int = 0, delay: Double = 0) -> some View {
        modifier(RiseIn(delay: delay + Double(index) * 0.045))
    }

    /// Pop into place after `delay` seconds.
    func popIn(delay: Double = 0) -> some View {
        modifier(PopIn(delay: delay))
    }

    func bobbing() -> some View {
        modifier(Bob())
    }
}
