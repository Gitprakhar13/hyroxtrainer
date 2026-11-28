import Charts
import DesignSystem
import HyroxCore
import SwiftUI

/// Progress (V4): predicted finish over time, the eight stations, and the
/// person's workout history. Pull down to refresh.
struct ProgressTabView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let plan = app.plans.activePlan {
            live(plan)
        } else {
            sample
        }
    }

    // MARK: Sample

    private var sample: some View {
        let plan = app.sample
        let trend = plan.predictedTrend
        let faster = (trend.first ?? 0) - (trend.last ?? 0)
        return Screen(title: "Progress") {
            Pill("Sample")
        } content: {
            PredictionCard(
                trend: trend,
                goal: plan.goalSeconds,
                headline: "On pace for \(RaceTime.format(plan.predictedSeconds)), \(Pace.format(max(0, plan.predictedSeconds - plan.goalSeconds))) off goal",
                badge: faster > 0 ? "\(Pace.format(faster)) faster" : nil
            )
            .riseIn()
            StationsGrid(stations: Stations.names.enumerated().map { i, name in
                StationStatus(index: i, name: name, onPace: plan.stationsOnPace[i],
                              note: plan.stationsOnPace[i] ? "On pace" : "Needs work")
            })
            FitnessSection()
            MakeItMineButton(compact: false).frame(maxWidth: .infinity)
        }
        .refreshable { await app.health.refresh() }
    }

    // MARK: Live

    private func live(_ plan: PlanTree) -> some View {
        let gaps = plan.prediction?.stationGapSeconds
        return Screen(title: "Progress", eyebrow: plan.name) {
            EmptyView()
        } content: {
            if let prediction = plan.prediction {
                let goal = plan.goal?.targetSeconds
                PredictionCard(
                    trend: [prediction.totalSeconds],
                    goal: goal,
                    headline: goal.map { g in
                        prediction.totalSeconds <= g
                            ? "On pace for \(RaceTime.format(prediction.totalSeconds)), under goal"
                            : "On pace for \(RaceTime.format(prediction.totalSeconds)), \(Pace.format(prediction.totalSeconds - g)) off goal"
                    } ?? "Predicted finish \(RaceTime.format(prediction.totalSeconds))",
                    badge: nil
                )
                .riseIn()
                StationsGrid(stations: Stations.names.enumerated().map { i, name in
                    let gap = gaps?[safe: i]
                    return StationStatus(index: i, name: name, onPace: (gap ?? 1) <= 0,
                                         note: gap.map { $0 <= 0 ? "On pace" : "+\(Pace.format($0)) behind" } ?? "No target yet")
                })
            } else {
                Card {
                    Label("Add a 5 km time in Profile to see your predicted finish and station targets.",
                          systemImage: "stopwatch").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                }
            }
            FitnessSection()
            HistoryList(plan: plan, logs: app.plans.history, pending: app.plans.pendingLogs.count)
        }
        .refreshable {
            await app.plans.refresh()
            await app.health.logMatchedWorkouts(app.plans)
            await app.plans.refreshHistory()
            await app.health.refresh()
        }
        .task { await app.plans.refreshHistory() }
    }
}

// MARK: - Prediction

/// Predicted finish with a line drawing in, a goal rule and an end dot.
struct PredictionCard: View {
    let trend: [Int]
    let goal: Int?
    let headline: String
    let badge: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    /// Minutes, padded around the trend and the goal so the line has room.
    private var yDomain: ClosedRange<Double> {
        let values = trend.map { Double($0) / 60 } + (goal.map { [Double($0) / 60] } ?? [])
        let lo = (values.min() ?? 0) - 1.5, hi = (values.max() ?? 1) + 1
        return lo...hi
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Predicted finish").font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                    Spacer()
                    if let badge {
                        Pill(badge, symbol: "arrow.up", foreground: Palette.greenText, background: Palette.greenTint)
                            .popIn(delay: 0.7)
                    }
                }
                Text(headline).font(.system(.title3, weight: .bold))
                if trend.count > 1 {
                    Chart {
                        ForEach(Array(trend.enumerated()), id: \.offset) { week, seconds in
                            AreaMark(x: .value("Week", week + 1),
                                     yStart: .value("Floor", yDomain.lowerBound),
                                     yEnd: .value("Minutes", Double(seconds) / 60))
                                .foregroundStyle(LinearGradient(colors: [Palette.stations[4].opacity(drawn ? 0.22 : 0), .clear],
                                                                startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.monotone)
                            LineMark(x: .value("Week", week + 1), y: .value("Minutes", Double(seconds) / 60))
                                .foregroundStyle(LinearGradient(colors: [Palette.accent, Palette.stations[4]], startPoint: .leading, endPoint: .trailing))
                                .lineStyle(StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.monotone)
                        }
                        if let last = trend.last {
                            PointMark(x: .value("Week", trend.count), y: .value("Minutes", Double(last) / 60))
                                .foregroundStyle(Palette.stations[4])
                                .symbolSize(drawn ? 140 : 0)
                        }
                        if let goal {
                            RuleMark(y: .value("Goal", Double(goal) / 60))
                                .foregroundStyle(Palette.green)
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
                                .annotation(position: .bottom, alignment: .trailing) {
                                    Text("Goal \(RaceTime.format(goal))").font(.system(.caption, weight: .semibold)).foregroundStyle(Palette.greenText)
                                }
                        }
                    }
                    .chartYScale(domain: yDomain)
                    .chartXScale(domain: 1...trend.count)
                    .chartXAxis {
                        AxisMarks(preset: .aligned, values: Array(1...trend.count)) { value in
                            AxisValueLabel { Text("Wk \(value.as(Int.self) ?? 0)").font(Typo.caption2) }
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 150)
                    .mask(alignment: .leading) {
                        GeometryReader { geo in
                            Rectangle().frame(width: drawn ? geo.size.width : 0)
                        }
                    }
                    .accessibilityLabel("Predicted finish by week, from \(RaceTime.format(trend.first ?? 0)) to \(RaceTime.format(trend.last ?? 0))")
                }
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : .timingCurve(0.3, 0.7, 0.2, 1, duration: 0.7)) { drawn = true }
        }
    }
}

// MARK: - Stations

struct StationStatus: Identifiable {
    var index: Int
    var name: String
    var onPace: Bool
    var note: String
    var id: Int { index }
}

/// Two columns of station tiles in race order; behind stations get a red edge.
struct StationsGrid: View {
    let stations: [StationStatus]

    var body: some View {
        SectionTitle(title: "Stations", detail: "\(stations.filter(\.onPace).count) of 8 on pace")
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(stations) { s in
                HStack(spacing: 10) {
                    Text("\(s.index + 1)").font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(Palette.stations[s.index], in: Circle())
                    VStack(alignment: .leading, spacing: 0) {
                        Text(s.name.replacingOccurrences(of: "Burpee broad jumps", with: "Burpee jumps"))
                            .font(.system(.subheadline, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text(s.note).font(.system(.caption, weight: s.onPace ? .medium : .bold))
                            .foregroundStyle(s.onPace ? Palette.greenText : Palette.warning)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                    .stroke(s.onPace ? .clear : Palette.warningBorder, lineWidth: 2))
                .accessibilityElement(children: .combine)
                .popIn(delay: 0.35 + Double(s.index) * 0.045)
            }
        }
    }
}

// MARK: - History

/// Every logged workout, newest first, grouped by week.
struct HistoryList: View {
    let plan: PlanTree?
    let logs: [WorkoutLog]
    var pending = 0

    var body: some View {
        SectionTitle(title: "History", detail: logs.isEmpty ? nil : "\(logs.filter { $0.status != .skipped }.count) workouts")
        if pending > 0 {
            Pill("\(pending) waiting to sync", symbol: "icloud.and.arrow.up", foreground: Palette.accentText, background: Palette.blueTint)
        }
        if logs.isEmpty {
            Card {
                HStack(spacing: 12) {
                    IconTile("clock.arrow.circlepath", color: Palette.accent, tint: Palette.blueTint)
                    Text("Workouts you log show up here. Start today's session from Today.")
                        .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                }
            }
        } else {
            VStack(spacing: Metrics.rowSpacing) {
                ForEach(Array(logs.prefix(60).enumerated()), id: \.element.id) { i, log in
                    let session = plan?.weeks.flatMap(\.sessions).first { $0.id == log.sessionId }
                    let kind = session?.kind ?? TrainingKind(rawValue: log.kind) ?? .run
                    SessionRowView(
                        kind: kind,
                        title: session?.title ?? kind.label,
                        subtitle: subtitle(log),
                        isDone: log.status == .completed
                    )
                    .riseIn(min(i, 10))
                }
            }
        }
    }

    private func subtitle(_ log: WorkoutLog) -> String {
        var parts = [log.completedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())]
        if log.status != .completed { parts.append(log.status.label) }
        if let m = log.durationMinutes { parts.append("\(m) min") }
        if let rpe = log.rpe { parts.append("RPE \(rpe)") }
        if log.painFlag { parts.append("pain noted") }
        return parts.joined(separator: " · ")
    }
}
