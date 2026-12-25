import Charts
import DesignSystem
import HyroxCore
import SwiftUI

// Progress, B + C revamp (Prakhar 2026-12-06): every card leads with what it
// means and what to do, and the chart backs it up. Missing data turns into
// an action (connect Health, run with the Watch, enter a 5 km time).

extension ProgressInsights.Tone {
    var color: Color {
        switch self {
        case .good: ScreenColor.progress.accent
        case .watch: Palette.rest
        case .info: ScreenColor.progress.accent
        }
    }

    var text: Color {
        switch self {
        case .good: Palette.textPrimary
        case .watch: Palette.textSecondary
        case .info: Palette.textPrimary
        }
    }
}

extension Palette {
    /// Amber for "watch" verdicts: a nudge, not an error.
    /// "Worth watching" is neutral (design system: no amber).
    static let caution = Palette.textSecondary
    static let cautionText = Palette.textSecondary
    static let cautionTint = Palette.fill
}

// MARK: - Race readiness (B)

struct ReadinessCard: View {
    let summary: ProgressSummary
    let insights: ProgressInsights
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    private var planFraction: Double {
        guard let n = summary.planWeek, summary.planWeeks > 0 else { return 0 }
        return min(1, Double(n) / Double(summary.planWeeks))
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                HStack(spacing: Metrics.space4) {
                    ring.frame(width: 80, height: 80)
                    VStack(alignment: .leading, spacing: Metrics.space1) {
                        Text(caption).font(Typo.caption).foregroundStyle(Palette.textPrimary)
                        Text(insights.headline).font(Typo.title).fixedSize(horizontal: false, vertical: true)
                        Text(insights.headlineDetail).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                VStack(spacing: Metrics.space3) {
                    ForEach(insights.pillars) { pillar in
                        VStack(alignment: .leading, spacing: Metrics.space2) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(pillar.title).font(Typo.subheadStrong)
                                Spacer(minLength: 8)
                                Text(pillar.verdict).font(Typo.subhead)
                                    .foregroundStyle(pillar.tone.text)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Palette.fill)
                                    Capsule().fill(pillar.tone.color)
                                        .frame(width: max(pillar.fraction > 0 ? 10 : 0, geo.size.width * (drawn ? pillar.fraction : 0)))
                                }
                            }
                            .frame(height: 10)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : Motion.draw.delay(0.2)) { drawn = true }
        }
    }

    private var caption: String {
        if let w = summary.weeksToRace { return w == 0 ? "Race week" : "Race readiness · race in \(w) \(w == 1 ? "week" : "weeks")" }
        return "Race readiness"
    }

    private let ringLine: CGFloat = 9

    private var ring: some View {
        ZStack {
            Circle().stroke(Palette.fill, lineWidth: ringLine).padding(ringLine / 2)
            Circle()
                .trim(from: 0, to: drawn ? max(0.02, planFraction) : 0)
                .stroke(ScreenColor.progress.accent, style: StrokeStyle(lineWidth: ringLine, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(ringLine / 2)
            VStack(spacing: 0) {
                if let n = summary.planWeek, summary.planWeeks > 0 {
                    Text("\(n)/\(summary.planWeeks)").font(Typo.headline).monospacedDigit()
                        .minimumScaleFactor(0.7)
                    Text("weeks").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                } else {
                    Text("\(summary.thisWeekDone)").font(Typo.title).monospacedDigit()
                    Text("this week").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - This week in three lines (C)

struct ThisWeekCard: View {
    let lines: [ProgressInsights.Line]

    var body: some View {
        SectionCard(title: "This week in three lines") {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                ForEach(lines) { line in
                    HStack(alignment: .top, spacing: Metrics.space3) {
                        Image(systemName: symbol(line.kind))
                            .font(Typo.caption)
                            .foregroundStyle(color(line.kind).0)
                            .frame(width: 28, height: 28)
                            .background(color(line.kind).1, in: Circle())
                        Text("\(Text(line.title + ":").fontWeight(.semibold)) \(line.text)")
                            .font(Typo.subhead)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Metrics.space1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func symbol(_ kind: ProgressInsights.Line.Kind) -> String {
        switch kind {
        case .working: "checkmark"
        case .watch: "exclamationmark"
        case .next: "arrow.right"
        }
    }

    private func color(_ kind: ProgressInsights.Line.Kind) -> (Color, Color) {
        switch kind {
        case .working: (Palette.textPrimary, ScreenColor.progress.tint)
        case .watch: (Palette.textSecondary, Palette.fill)
        case .next: (Palette.textPrimary, Palette.fill)
        }
    }
}

// MARK: - Easy running (C)

/// Weekly share of run time in heart rate zones 1 and 2, against the
/// 75-85% target band. Needs Apple Health.
struct EasyRunningCard: View {
    @Environment(AppModel.self) private var app
    let insights: ProgressInsights
    /// Guests see the sample's numbers whatever Health says.
    var sample = false

    var body: some View {
        SectionCard(title: "Easy running", detail: "% of run heart-rate time") {
            if !sample, case .notConnected = app.health.state {
                ConnectHealthRow()
            } else {
                if !insights.easyWeeks.isEmpty { chart }
                Text(insights.easyCaption).font(Typo.subhead)
                    .foregroundStyle(insights.easyTone == .watch ? Palette.textSecondary : Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Easy running grows the engine that carries you through 8 × 1 km. Keep your heart rate under \(insights.easyCapBPM), walking when you need to. Hard days stay hard.")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The band's name sits above the chart, where no bar covers it.
    private var chart: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            HStack(spacing: Metrics.space2) {
                Capsule().fill(ScreenColor.progress.tint).frame(width: Metrics.space4, height: Metrics.space2)
                Text("Target 75–85%").font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            .accessibilityHidden(true)
            bars
        }
    }

    private var bars: some View {
        let last = insights.easyWeeks.last
        let from = (insights.easyWeeks.first?.weekStart ?? .now).addingTimeInterval(-3.5 * 86_400)
        let to = (last?.weekStart ?? .now).addingTimeInterval(10.5 * 86_400)
        return Chart {
            RectangleMark(xStart: .value("From", from), xEnd: .value("To", to),
                          yStart: .value("Low", 75), yEnd: .value("High", 85))
                .foregroundStyle(ScreenColor.progress.tint)
            ForEach(insights.easyWeeks) { week in
                BarMark(x: .value("Week", week.weekStart, unit: .weekOfYear), y: .value("Easy", week.share * 100), width: .ratio(0.6))
                    .foregroundStyle(color(week.share))
                    .cornerRadius(5)
                    .annotation(position: .top) {
                        if week.id == last?.id {
                            Text(ProgressInsights.percent(week.share)).font(Typo.caption)
                        }
                    }
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
        .frame(height: 150)
        .accessibilityLabel("Easy share by week")
        .accessibilityValue(last.map { "\(ProgressInsights.percent($0.share)) this week, target 75 to 85 percent" } ?? "")
    }

    private func color(_ share: Double) -> Color {
        share >= ProgressInsights.easyTarget ? ScreenColor.progress.accent : share < ProgressInsights.easyWatch ? Palette.rest : ScreenColor.progress.accent
    }
}

/// Connect Apple Health, for the cards that need it.
struct ConnectHealthRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            HStack(spacing: Metrics.space3) {
                IconTile(symbol: "heart.fill", color: Palette.health)
                Text("Connect Apple Health to see how easy your runs are and how your engine is changing.")
                    .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Connect Apple Health") { Task { await app.health.connect() } }
                .buttonStyle(.primary)
        }
    }
}

// MARK: - Fitness signal (C)

struct FitnessSignalCard: View {
    @Environment(AppModel.self) private var app
    let insights: ProgressInsights
    var sample = false

    var body: some View {
        switch sample ? nil : app.health.state {
        case .unavailable?, .notConnected?:
            EmptyView()
        default:
            SectionCard(title: "Fitness signal", detail: "resting heart rate") {
                if insights.restingHR.count > 1 { chart }
                HStack(alignment: .firstTextBaseline, spacing: Metrics.space2) {
                    if let verdict = insights.fitnessVerdict {
                        Text(verdict + ".").font(Typo.subhead).foregroundStyle(insights.fitnessTone.text)
                    }
                    Text(insights.fitnessCaption).font(Typo.subhead)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                if !insights.extraSignals.isEmpty {
                    VStack(alignment: .leading, spacing: Metrics.space1) {
                        ForEach(insights.extraSignals, id: \.self) { line in
                            Text(line).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
            }
        }
    }

    private var chart: some View {
        let points = insights.restingHR
        let values = points.map(\.value)
        let low = (values.min() ?? 50) - 4, high = (values.max() ?? 70) + 4
        return Chart {
            ForEach(points) { p in
                LineMark(x: .value("Week", p.date), y: .value("bpm", p.value))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(ScreenColor.progress.accent)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            if let last = points.last {
                PointMark(x: .value("Week", last.date), y: .value("bpm", last.value))
                    .foregroundStyle(ScreenColor.progress.accent)
                    .symbolSize(90)
                    .annotation(position: .top, alignment: .trailing) {
                        Text("\(Int(last.value.rounded())) a minute").font(Typo.caption)
                    }
            }
        }
        .chartYScale(domain: low...high)
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 3)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
        .frame(height: 110)
        .accessibilityLabel("Resting heart rate by week")
        .accessibilityValue(points.last.map { "\(Int($0.value.rounded())) beats per minute now" } ?? "")
    }
}

// MARK: - Stations (B: practice radar, or time against goal pace)

struct StationsInsightCard: View {
    let summary: ProgressSummary
    let insights: ProgressInsights
    @State private var mode: Mode?
    @State private var selected: Int?

    enum Mode: String, CaseIterable, Identifiable {
        case practice = "Practice", goal = "vs Goal Pace"
        var id: String { rawValue }
    }

    private var current: Mode { mode ?? (summary.hasStationData ? .goal : .practice) }

    var body: some View {
        SectionCard(title: "Stations", detail: current == .practice ? "sessions, last 12 weeks" : "\(summary.stationsOnPace) of 8 on goal pace") {
            if summary.hasStationData {
                Picker("Show", selection: Binding(get: { current }, set: { m in withAnimation(Motion.smooth) { mode = m } })) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if current == .practice {
                Text(insights.practiceCaption).font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
                // A chart of nothing is just a big empty shape, so the eight
                // stations stand in a row until one is practised.
                if insights.practice.contains(where: { $0.sessions > 0 }) {
                    PracticeRadar(practice: insights.practice).frame(maxWidth: .infinity)
                } else {
                    StationRow()
                }
                if !summary.hasStationData {
                    Text("Add your 5 km time at the top of this page and this card can also show estimated time per station against your goal.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                let focus = summary.focus.map { summary.stations[$0].name }
                Text(focus.map { "\($0) is your biggest gap to goal pace. Your plan works on it next." }
                     ?? "Every station is on goal pace. Keep it there.")
                    .font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
                StationRadar(stations: summary.stations, selected: selected ?? summary.focus ?? 0) { i in
                    withAnimation(Motion.snappy) { selected = i }
                }
                .frame(maxWidth: .infinity)
                if let station = summary.stations[safe: selected ?? summary.focus ?? 0] {
                    StationDetail(station: station, isFocus: station.index == summary.focus,
                                  support: station.index == summary.focus ? summary.support : [])
                        .id(station.index)
                        .transition(.opacity)
                }
                Text("Estimated from your running until you log real station times.")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// The eight stations in race order, before any has been practised.
private struct StationRow: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Glyph.stations, id: \.self) { glyph in
                IconTile(glyph, size: 32, quiet: true).frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Station practice")
        .accessibilityValue("None of the eight stations yet")
    }
}

/// Eight spokes in race order; the filled shape reaches out with sessions done.
struct PracticeRadar: View {
    let practice: [ProgressInsights.Practice]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    private let size = CGSize(width: 330, height: 260)
    private let radius: CGFloat = 92

    var body: some View {
        let top = Double(max(4, practice.map(\.sessions).max() ?? 0))
        let levels = practice.map { $0.sessions == 0 ? 0.06 : 0.2 + 0.8 * Double($0.sessions) / top }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        ZStack {
            Group {
                RadarPolygon(values: Array(repeating: 1, count: 8)).fill(Palette.background)
                ForEach([1.0, 0.66, 0.33], id: \.self) { v in
                    RadarPolygon(values: Array(repeating: v, count: 8)).stroke(Palette.fill, lineWidth: 1.5)
                }
                Group {
                    RadarPolygon(values: levels).fill(ScreenColor.progress.accent.opacity(0.18))
                    RadarPolygon(values: levels).stroke(ScreenColor.progress.accent, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                }
                .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                .opacity(shown ? 1 : 0)
            }
            .frame(width: radius * 2, height: radius * 2)
            .position(center)

            ForEach(practice) { p in
                let l = RadarPolygon.point(p.index, count: 8, radius: radius + StationRadar.labelGap(p.index), center: center)
                Text(p.sessions > 0 ? "\(StationRadar.short[p.index]) · \(p.sessions)" : StationRadar.short[p.index])
                    .font(Typo.caption)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(p.sessions > 0 ? Palette.textPrimary : Palette.textSecondary)
                    .frame(width: 96)
                    .position(l)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Station practice")
        .accessibilityValue(practice.map { "\($0.name) \($0.sessions)" }.joined(separator: ", "))
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : Motion.bouncy.delay(0.2)) { shown = true }
        }
    }
}

// MARK: - Streak (B + C)

struct StreakCard: View {
    let insights: ProgressInsights

    var body: some View {
        SectionCard(title: "Streak") {
            HStack(alignment: .center, spacing: Metrics.space3) {
                Image(systemName: insights.streakBadgeEarned ? "rosette" : "lock.fill")
                    .font(Typo.headline)
                    .foregroundStyle(insights.streakBadgeEarned ? ScreenColor.progress.text : Palette.rest)
                    .frame(width: Metrics.iconTile, height: Metrics.iconTile)
                    .background(insights.streakBadgeEarned ? ScreenColor.progress.tint : Palette.restTint,
                                in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
                    .accessibilityLabel(insights.streakBadgeEarned ? "4-week streak badge earned" : "4-week streak badge, locked")
                Text(insights.streakCaption).font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
            }
        } accessory: {
            Text(insights.streakTitle).font(Typo.caption).foregroundStyle(Palette.textPrimary)
        }
    }
}

// MARK: - Hero: predicted finish and the weeks behind it

/// Progress's hero card (design system): the predicted finish rolls in, or,
/// before there's a 5 km time, this week's sessions. The last weeks' bars
/// rise under it, like the step-counter share card.
struct ProgressTop: View {
    let summary: ProgressSummary
    let insights: ProgressInsights
    var sample = false
    @State private var entering = false
    @State private var drawn = false
    @Environment(\.screenColor) private var screen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            if let predicted = summary.predictedSeconds {
                Text("Predicted finish").font(Typo.headline)
                HeroNumber(RaceTime.format(predicted))
                if let goal = summary.goalSeconds {
                    Label(predicted <= goal ? "Under your \(RaceTime.format(goal)) goal. Keep it there."
                                            : "\(Pace.format(predicted - goal)) to find for your \(RaceTime.format(goal)) goal.",
                          systemImage: predicted <= goal ? "checkmark.circle.fill" : "arrow.down.right")
                        .font(Typo.subhead)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(insights.fiveKmSeconds.map { "From your 5 km time of \(Pace.format($0))." }
                     ?? "From the running time in your plan.")
                    .font(Typo.subhead)
            } else {
                Text("This week").font(Typo.headline)
                HStack(alignment: .lastTextBaseline, spacing: Metrics.space2) {
                    HeroNumber("\(summary.thisWeekDone)")
                    Text("of \(summary.thisWeekPlanned) sessions").font(Typo.body)
                }
                .accessibilityElement(children: .combine)
                Text("Add a recent 5 km time to see your predicted finish and station times against your goal.")
                    .font(Typo.subhead)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if insights.bars.contains(where: { $0.done > 0 }) { bars }
            if !sample {
                Button(summary.predictedSeconds == nil ? "Enter 5 km Time" : "Update 5 km Time") { entering = true }
                    .buttonStyle(summary.predictedSeconds == nil ? OnHeroButtonStyle() : OnHeroButtonStyle(secondary: true))
                    .padding(.top, Metrics.space1)
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : Motion.draw.delay(0.2)) { drawn = true }
        }
        .sheet(isPresented: $entering) { FiveKSheet(current: insights.fiveKmSeconds) }
    }

    private let barHeight: CGFloat = 32

    /// One bar per week: white for sessions done, the deep blue track for the
    /// week's plan. Bars rise one after another.
    private var bars: some View {
        VStack(alignment: .leading, spacing: Metrics.space1) {
            HStack(alignment: .bottom, spacing: Metrics.space2) {
                ForEach(Array(insights.bars.enumerated()), id: \.element.id) { i, bar in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: Metrics.space1, style: .continuous)
                            .fill(screen.onTopFill)
                        RoundedRectangle(cornerRadius: Metrics.space1, style: .continuous)
                            .fill(screen.onTop)
                            .frame(height: barHeight * (drawn ? max(bar.isFuture ? 0 : 0.04, bar.fraction) : 0))
                            .animation(reduceMotion ? Motion.reduced : Motion.draw.delay(0.2 + Double(i) * 0.03), value: drawn)
                    }
                    .frame(height: barHeight)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Week \(bar.number)")
                    .accessibilityValue(bar.isFuture ? "Coming up" : "\(bar.done) of \(bar.planned) sessions")
                }
            }
            HStack {
                Text("Week \(insights.bars.first?.number ?? 1)")
                Spacer()
                Text("Week \(insights.bars.last?.number ?? 1)")
            }
            .font(Typo.caption)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - 5 km time entry (Progress and Profile)

struct FiveKSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let current: Int?
    @State private var minutes: Int
    @State private var seconds: Int
    @State private var saving = false
    @State private var failed: String?

    init(current: Int?) {
        self.current = current
        let start = current ?? 30 * 60
        _minutes = State(initialValue: start / 60)
        _seconds = State(initialValue: start % 60)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                Text("Your recent 5 km time").font(Typo.title)
                Text("We use it to predict your finish and set your run paces. Your sessions stay the same.")
                    .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 0) {
                    Picker("Minutes", selection: $minutes) {
                        ForEach(12...90, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    .fiveKPickerStyle()
                    Picker("Seconds", selection: $seconds) {
                        ForEach(0..<60, id: \.self) { Text(String(format: "%02d seconds", $0)).tag($0) }
                    }
                    .fiveKPickerStyle()
                }
                .frame(height: 170)
                Text("That's \(Pace.format((minutes * 60 + seconds) / 5)) per km.")
                    .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                if let failed {
                    Label(failed, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
                }
                Spacer(minLength: 0)
                Button {
                    Task { await save() }
                } label: {
                    if saving { ProgressView().tint(Palette.onAccent) } else { Text("Save 5 km Time") }
                }
                .buttonStyle(.primary)
                .disabled(saving || app.plans.activePlan == nil)
            }
            .padding(Metrics.space5)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        saving = true
        defer { saving = false }
        if await app.plans.setFiveK(seconds: minutes * 60 + seconds) {
            dismiss()
        } else {
            failed = app.plans.errorMessage ?? "That time couldn't be saved. Try again."
        }
    }
}

private extension View {
    /// Wheels on iPhone; the package also builds for macOS in CI.
    @ViewBuilder func fiveKPickerStyle() -> some View {
        #if os(iOS)
        pickerStyle(.wheel)
        #else
        pickerStyle(.menu)
        #endif
    }
}
