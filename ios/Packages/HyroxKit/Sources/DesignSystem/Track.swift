import SwiftUI

/// One part of a race or a session on the track: a run is thin, anything
/// else is thick.
public struct TrackPart: Equatable, Sendable {
    public var isRun: Bool
    /// How much of it is done, 0 to 1.
    public var fill: Double

    public init(isRun: Bool, fill: Double) {
        self.isRun = isRun
        self.fill = min(max(fill, 0), 1)
    }
}

/// The app's signature as a line, `onHero` on the main blend: where you are in
/// the session, at the top of the live workout.
public struct TrackLine: View {
    private let parts: [TrackPart]
    private let current: Int

    public init(_ parts: [TrackPart], current: Int) {
        self.parts = parts
        self.current = current
    }

    public var body: some View {
        HStack(spacing: Metrics.space1) {
            ForEach(parts.indices, id: \.self) { i in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.onHero.opacity(i == current ? 0.45 : 0.22))
                        Capsule().fill(Palette.onHero).frame(width: geo.size.width * parts[i].fill)
                            .animation(Motion.tick, value: parts[i].fill)
                    }
                }
                .frame(height: parts[i].isRun ? 5 : 8)
            }
        }
        .frame(height: 8)
    }
}

/// The same track as a ring, closing part by part when `drawn` turns true.
public struct TrackRing<Center: View>: View {
    private let parts: [TrackPart]
    private let drawn: Bool
    private let animated: Bool
    private let center: Center
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ parts: [TrackPart], drawn: Bool, animated: Bool = true, @ViewBuilder center: () -> Center) {
        self.parts = parts
        self.drawn = drawn
        self.animated = animated
        self.center = center()
    }

    private let width: CGFloat = 18

    public var body: some View {
        ZStack {
            ForEach(parts.indices, id: \.self) { i in
                let (from, to) = span(i)
                let line = StrokeStyle(lineWidth: parts[i].isRun ? width * 0.36 : width)
                Circle().trim(from: from, to: to).stroke(Palette.onHero.opacity(0.2), style: line)
                Circle().trim(from: from, to: drawn ? from + (to - from) * parts[i].fill : from)
                    .stroke(Palette.onHero, style: line)
                    .animation(animation(i), value: drawn)
            }
            .rotationEffect(.degrees(-90))
            .padding(width / 2)
            center
        }
    }

    /// Thick parts are longer than runs, with an even gap between all.
    private func span(_ i: Int) -> (CGFloat, CGFloat) {
        guard parts.count > 1 else { return (0, 1) }
        let gap = 0.012
        let sizes = parts.map { $0.isRun ? 0.55 : 1.0 }
        let scale = (1 - gap * Double(parts.count)) / sizes.reduce(0, +)
        let start = sizes.prefix(i).reduce(0, +) * scale + gap * (Double(i) + 0.5)
        return (start, start + sizes[i] * scale)
    }

    /// The whole ring closes in under a second, whatever the number of parts.
    private func animation(_ i: Int) -> Animation? {
        guard animated else { return nil }
        return reduceMotion ? Motion.reduced : Motion.snappy.delay(Double(i) * 0.6 / Double(max(parts.count, 1)))
    }
}

/// A huge word in outline only: texture for the finish and the share poster.
public struct OutlinedWord: View {
    private let word: String

    public init(_ word: String) { self.word = word }

    public var body: some View {
        // SwiftUI can't stroke text, so eight copies around the letters make
        // the line and the letters themselves are cut out again.
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let angle = Double(i) * .pi / 4
                letters.offset(x: cos(angle) * 1.5, y: sin(angle) * 1.5)
            }
            letters.blendMode(.destinationOut)
        }
        .compositingGroup()
        .accessibilityElement()
        .accessibilityLabel(word)
        .accessibilityAddTraits(.isStaticText)
    }

    private var letters: some View {
        Text(word)
            .font(.system(size: 72, weight: .bold)) // fixed art: texture, scales to its width
            .lineLimit(1).minimumScaleFactor(0.4)
    }
}
