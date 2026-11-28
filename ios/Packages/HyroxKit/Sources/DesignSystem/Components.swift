import HyroxCore
import SwiftUI

/// Rounded card used for every block of content.
public struct Card<Content: View>: View {
    private let background: Color
    private let content: Content

    public init(background: Color = Palette.surface, @ViewBuilder content: () -> Content) {
        self.background = background
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(background, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

/// Rounded square holding a training-kind icon.
public struct KindBadge: View {
    private let kind: TrainingKind
    private let size: CGFloat

    public init(_ kind: TrainingKind, size: CGFloat = 40) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(kind.color)
            .frame(width: size, height: size)
            .background(kind.tint, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Progress ring, used for weekly adherence and goal progress.
public struct ProgressRing: View {
    private let progress: Double
    private let color: Color
    private let lineWidth: CGFloat

    public init(progress: Double, color: Color = Palette.orange, lineWidth: CGFloat = 10) {
        self.progress = min(max(progress, 0), 1)
        self.color = color
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityElement()
        .accessibilityValue(Text("\(Int(progress * 100)) percent"))
    }
}

/// Big filled button for the one main action on a screen.
public struct PrimaryButtonStyle: ButtonStyle {
    private let background: Color
    private let foreground: Color

    public init(background: Color = Palette.orange, foreground: Color = Palette.ink) {
        self.background = background
        self.foreground = foreground
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: Metrics.buttonRadius, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// Outlined button for a secondary choice.
public struct OutlineButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(Palette.ink)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.buttonRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.buttonRadius, style: .continuous)
                    .stroke(Palette.line, lineWidth: 1.5)
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

public extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

public extension ButtonStyle where Self == OutlineButtonStyle {
    static var outline: OutlineButtonStyle { OutlineButtonStyle() }
}
