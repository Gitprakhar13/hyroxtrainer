import Charts
import DesignSystem
import HyroxCore
import SwiftUI

struct ProgressTabView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let plan = app.sample
        Screen(title: "Progress") {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("PREDICTED FINISH").font(Typo.micro).foregroundStyle(Palette.textSecondary)
                    HStack(alignment: .firstTextBaseline) {
                        Text(RaceTime.format(plan.predictedSeconds)).font(.system(size: 34, weight: .black))
                        Text("goal \(RaceTime.format(plan.goalSeconds))").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                    Chart {
                        ForEach(Array(plan.predictedTrend.enumerated()), id: \.offset) { week, seconds in
                            LineMark(x: .value("Week", week + 1), y: .value("Minutes", Double(seconds) / 60))
                                .foregroundStyle(Palette.orange)
                                .interpolationMethod(.catmullRom)
                            PointMark(x: .value("Week", week + 1), y: .value("Minutes", Double(seconds) / 60))
                                .foregroundStyle(Palette.orange)
                        }
                        RuleMark(y: .value("Goal", Double(plan.goalSeconds) / 60))
                            .foregroundStyle(Palette.teal)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                            .annotation(position: .top, alignment: .leading) {
                                Text("Goal").font(Typo.micro).foregroundStyle(Palette.teal)
                            }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXAxisLabel("Week")
                    .frame(height: 160)
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Where the time is").font(Typo.headline)
                    let maxGap = Double(plan.segments.map(\.gapSeconds).max() ?? 1)
                    ForEach(plan.segments) { segment in
                        HStack(spacing: 10) {
                            KindBadge(segment.kind, size: 30)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(segment.name).font(.system(size: 14, weight: .bold))
                                    Spacer()
                                    Text("+\(segment.gapSeconds)s").font(.system(size: 13, weight: .heavy))
                                        .foregroundStyle(segment.kind.color)
                                }
                                GeometryReader { geo in
                                    Capsule().fill(segment.kind.tint)
                                        .overlay(alignment: .leading) {
                                            Capsule().fill(segment.kind.color)
                                                .frame(width: geo.size.width * Double(segment.gapSeconds) / maxGap)
                                        }
                                }
                                .frame(height: 8)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(segment.name), \(segment.gapSeconds) seconds behind target")
                    }
                }
            }
        }
    }
}
