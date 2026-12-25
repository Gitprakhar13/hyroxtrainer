import DesignSystem
import HyroxCore
import SwiftUI

// Training load (Prakhar, 2026-12-25): minutes times effort, this week
// against the athlete's own last four.

/// On Progress: what the week means, with its bars. A tap opens the rest.
struct TrainingLoadCard: View {
    let load: TrainingLoad
    let insights: ProgressInsights

    var body: some View {
        NavigationLink { TrainingLoadView(load: load, insights: insights) } label: {
            SectionCard(title: "Training load") {
                Text(load.headline + ".").font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
                LoadChart(load: load, height: 88)
            } accessory: {
                Image(systemName: "chevron.right").font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("trainingLoad")
    }
}

struct TrainingLoadView: View {
    let load: TrainingLoad
    let insights: ProgressInsights

    var body: some View {
        ColorPage(title: "Training load", headline: load.headline, detail: points) {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                Text(load.detail).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                LoadChart(load: load, height: 150)
            }
            VStack(alignment: .leading, spacing: Metrics.space3) {
                Text("This week").font(Typo.title).accessibilityAddTraits(.isHeader)
                if load.workouts.isEmpty {
                    Text("No workouts yet this week.").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                }
                ForEach(load.workouts) { workout in
                    HStack(spacing: Metrics.space3) {
                        KindBadge(workout.kind)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(workout.title).font(Typo.headline)
                            Text(workout.detail).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Metrics.space2)
                        Text(workout.points.formatted()).font(Typo.body).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if !trends.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    Text("Is it working? Last 12 weeks").font(Typo.title).accessibilityAddTraits(.isHeader)
                    ForEach(trends) { trend in
                        HStack(spacing: Metrics.space3) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(trend.name).font(Typo.headline)
                                Text(trend.detail).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: Metrics.space2)
                            Sparkline(values: trend.values).frame(width: 72, height: Metrics.iconTile)
                            Text(trend.verdict).font(Typo.subhead).frame(minWidth: 56, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var points: String {
        load.planned > load.points ? "\(load.points.formatted()) points so far, \(load.planned.formatted()) planned"
            : "\(counted(load.points, "point")) this week"
    }

    private var trends: [LoadTrend] {
        [LoadTrend.resting(insights.restingHR), LoadTrend.pace(insights.easyPace)].compactMap { $0 }
    }
}

/// The first weeks against the last ones, for a signal where lower is fitter.
struct LoadTrend: Identifiable {
    let name: String
    let detail: String
    let verdict: String
    let values: [Double]
    var id: String { name }

    /// Averages of the first and last three weeks; one week alone is noise.
    private static func ends(_ points: [FitnessSnapshot.Point]) -> (Double, Double)? {
        guard points.count >= 6 else { return nil }
        let average = { (p: ArraySlice<FitnessSnapshot.Point>) in p.map(\.value).reduce(0, +) / Double(p.count) }
        return (average(points.prefix(3)), average(points.suffix(3)))
    }

    static func resting(_ points: [FitnessSnapshot.Point]) -> LoadTrend? {
        guard let (first, last) = ends(points) else { return nil }
        let change = Int(last.rounded()) - Int(first.rounded())
        return LoadTrend(name: "Resting heart rate", detail: "\(Int(first.rounded())), now \(Int(last.rounded())) beats a minute",
                         verdict: change == 0 ? "Steady" : "\(abs(change)) \(change < 0 ? "lower" : "higher")", values: points.map(\.value))
    }

    static func pace(_ points: [FitnessSnapshot.Point]) -> LoadTrend? {
        guard let (first, last) = ends(points) else { return nil }
        let change = Int((last - first).rounded())
        return LoadTrend(name: "Easy pace",
                         detail: "\(Pace.format(Int(first.rounded()))), now \(Pace.format(Int(last.rounded()))) per km, same heart rate",
                         verdict: abs(change) < 5 ? "Steady" : change < 0 ? "Faster" : "Slower", values: points.map(\.value))
    }
}

/// Eight weeks of points over the usual range. This week is in the screen's
/// colour, with what is still planned as a dashed outline.
private struct LoadChart: View {
    let load: TrainingLoad
    let height: CGFloat
    @Environment(\.screenColor) private var screen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        let top = Double(max(load.weeks.map(\.points).max() ?? 0, load.planned, load.usual?.upperBound ?? 0, 1)) * 1.05
        let h = { (points: Int) in height * CGFloat(Double(points) / top) }
        VStack(spacing: Metrics.space1) {
            ZStack(alignment: .bottom) {
                if let usual = load.usual {
                    RoundedRectangle(cornerRadius: Metrics.space1, style: .continuous).fill(screen.tint)
                        .frame(height: h(usual.upperBound - usual.lowerBound))
                        .padding(.bottom, h(usual.lowerBound))
                }
                HStack(alignment: .bottom, spacing: Metrics.space2) {
                    ForEach(Array(load.weeks.enumerated()), id: \.element.id) { i, week in
                        VStack(spacing: 0) {
                            if week.isCurrent, load.planned > load.points {
                                bar.strokeBorder(screen.accent, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                                    .frame(height: h(load.planned - load.points))
                            }
                            bar.fill(week.isCurrent ? screen.accent : Palette.rest)
                                .frame(height: drawn ? h(week.points) : 0)
                                .animation(reduceMotion ? Motion.reduced : Motion.draw.delay(Double(i) * 0.03), value: drawn)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, Metrics.space2)
            }
            .frame(height: height, alignment: .bottom)
            HStack(spacing: Metrics.space2) {
                ForEach(Array(load.weeks.enumerated()), id: \.element.id) { i, week in
                    Text(week.isCurrent ? "Now" : i % 2 == 0 ? week.start.date().formatted(.dateTime.day().month(.abbreviated)) : "")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, Metrics.space2)
        }
        .onAppear { drawn = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Training load, last 8 weeks")
        .accessibilityValue(load.weeks.map { "\($0.isCurrent ? "this week" : $0.start.date().formatted(.dateTime.day().month())) \($0.points)" }
            .joined(separator: ", "))
    }

    private var bar: RoundedRectangle { RoundedRectangle(cornerRadius: Metrics.space1, style: .continuous) }
}

/// A trend without axes, beside its numbers.
private struct Sparkline: View {
    let values: [Double]
    @Environment(\.screenColor) private var screen

    var body: some View {
        GeometryReader { geo in
            let low = values.min() ?? 0, span = max((values.max() ?? 1) - low, 0.001)
            Path { path in
                for (i, v) in values.enumerated() {
                    let p = CGPoint(x: geo.size.width * CGFloat(i) / CGFloat(max(values.count - 1, 1)),
                                    y: geo.size.height * (0.85 - 0.7 * CGFloat((v - low) / span)))
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
            }
            .stroke(screen.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
