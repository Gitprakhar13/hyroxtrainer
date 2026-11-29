import Charts
import DesignSystem
import HyroxCore
import SwiftUI

/// Progress > Engine card: cardio and endurance trends from Apple Health
/// (TestFlight feedback item 6).
struct FitnessSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        switch app.health.state {
        case .unavailable:
            EmptyView()
        case .notConnected:
            SectionCard(title: "Engine") { connectContent }
        case .loading:
            SectionCard(title: "Engine") {
                HStack(spacing: 10) { ProgressView(); Text("Reading Apple Health").font(Typo.subhead) }
            }
        case .failed(let message):
            SectionCard(title: "Engine") {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
            }
        case .ready(let s):
            SectionCard(title: "Engine", detail: "Apple Health · 12 weeks") {
                if s.isEmpty {
                    Label("No heart data yet. Wear your Apple Watch on runs and workouts, and your trends show up here.",
                          systemImage: "applewatch").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        TrendTile(title: "VO2 max", unit: "ml/kg/min", points: s.vo2Max, higherIsBetter: true,
                                  format: { String(format: "%.1f", $0) }, color: Palette.accent, empty: "Comes from outdoor runs with your Watch")
                        TrendTile(title: "Resting heart rate", unit: "bpm", points: s.restingHeartRate, higherIsBetter: false,
                                  format: { "\(Int($0.rounded()))" }, color: Palette.recovery, empty: "Needs your Watch overnight")
                        TrendTile(title: "HRV", unit: "ms", points: s.hrv, higherIsBetter: true,
                                  format: { "\(Int($0.rounded()))" }, color: Palette.teal, empty: "Needs your Watch overnight")
                        TrendTile(title: "Pace at \(s.referenceHeartRate) bpm", unit: "/km", points: s.paceAtReferenceHR, higherIsBetter: false,
                                  format: { Pace.format(Int($0.rounded())) }, color: Palette.sim, empty: "Comes from runs with heart rate")
                    }
                    if !s.zones.isEmpty {
                        ZonesCard(weeks: s.zones, framed: false).padding(.top, 4)
                    }
                }
            }
        }
    }

    private var connectContent: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    IconTile("heart.fill", color: .white, tint: Color(hex: 0xE5484D))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Track your engine").font(Typo.headline)
                        Text("Connect Apple Health to see VO2 max, resting heart rate, HRV, heart rate zones and pace at the same heart rate. Watch workouts also count toward your plan.")
                            .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                Button("Connect Apple Health") { Task { await app.health.connect() } }
                    .buttonStyle(.primary)
                Text("Health data stays on this phone.").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
            }
    }
}

/// One stat: latest value, a sparkline, and the change since the first week.
struct TrendTile: View {
    let title: String
    let unit: String
    let points: [FitnessSnapshot.Point]
    let higherIsBetter: Bool
    let format: (Double) -> String
    let color: Color
    let empty: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                .minimumScaleFactor(0.8)
            if let last = points.last {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(format(last.value)).font(.system(.title2, weight: .heavy)).monospacedDigit()
                    Text(unit).font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                }
                if points.count > 1 {
                    Chart(points) { p in
                        LineMark(x: .value("Week", p.date), y: .value(title, p.value))
                            .interpolationMethod(.catmullRom)
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 34)
                }
                if let change = FitnessMath.change(points), abs(change) > 0.05 {
                    let better = (change > 0) == higherIsBetter
                    Label("\(format(abs(change))) \(change > 0 ? "up" : "down")",
                          systemImage: better ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(.caption, weight: .bold))
                        .foregroundStyle(better ? Palette.greenText : Palette.textSecondary)
                }
            } else {
                Text("No data yet").font(.system(.headline, weight: .bold))
                Text(empty).font(Typo.caption2).foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .padding(12)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Weekly minutes in each heart rate zone, stacked.
struct ZonesCard: View {
    let weeks: [FitnessSnapshot.ZoneWeek]
    /// Inside another card (Engine), drop the card background.
    var framed = true
    private let colors: [Color] = [Color(hex: 0x7FB2F0), Color(hex: 0x0FAE9C), Color(hex: 0x2F9E4F), Color(hex: 0xF5A623), Color(hex: 0xE5484D)]

    var body: some View {
        if framed {
            Card { content }
        } else {
            content
        }
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("Time in heart rate zones").font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                if let last = weeks.last {
                    let easy = last.minutes.prefix(2).reduce(0, +), total = last.minutes.reduce(0, +)
                    Text(total > 0 ? "\(Int(total.rounded())) min this week, \(Int((easy / total * 100).rounded()))% easy"
                                   : "No workouts with heart rate this week")
                        .font(.system(.headline, weight: .bold))
                }
                Chart {
                    ForEach(weeks) { week in
                        ForEach(0..<5, id: \.self) { z in
                            BarMark(x: .value("Week", week.weekStart, unit: .weekOfYear),
                                    y: .value("Minutes", week.minutes[safe: z] ?? 0))
                                .foregroundStyle(by: .value("Zone", "Zone \(z + 1)"))
                        }
                    }
                }
                .chartForegroundStyleScale(domain: (1...5).map { "Zone \($0)" }, range: colors)
                .chartLegend(position: .bottom, spacing: 8)
                .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .frame(height: 150)
                Text("Most Hyrox training should be easy (zones 1 and 2), with a little hard work on top.")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
    }
}
