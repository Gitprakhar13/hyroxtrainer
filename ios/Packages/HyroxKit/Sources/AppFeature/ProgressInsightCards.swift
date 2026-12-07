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
        case .good: Palette.green
        case .watch: Palette.caution
        case .info: Palette.accent
        }
    }

    var text: Color {
        switch self {
        case .good: Palette.greenText
        case .watch: Palette.cautionText
        case .info: Palette.accentText
        }
    }
}

extension Palette {
    /// Amber for "watch" verdicts: a nudge, not an error.
    static let caution = Color(light: 0xF5A623, dark: 0xFFB340)
    static let cautionText = Color(light: 0x9A5B00, dark: 0xFFB340)
    static let cautionTint = Color(light: 0xFFF3DC, dark: 0x3D2A0A)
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
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    ring.frame(width: 88, height: 88)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(caption).font(.system(.footnote, weight: .bold)).foregroundStyle(Palette.accentText)
                        Text(insights.headline).font(.system(.title3, weight: .heavy)).fixedSize(horizontal: false, vertical: true)
                        Text(insights.headlineDetail).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                VStack(spacing: 12) {
                    ForEach(insights.pillars) { pillar in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(pillar.title).font(.system(.subheadline, weight: .bold))
                                Spacer(minLength: 8)
                                Text(pillar.verdict).font(.system(.subheadline, weight: .semibold))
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

    private var ring: some View {
        ZStack {
            Circle().stroke(Palette.fill, lineWidth: 11)
            Circle()
                .trim(from: 0, to: drawn ? max(0.02, planFraction) : 0)
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if let n = summary.planWeek, summary.planWeeks > 0 {
                    Text("\(n)/\(summary.planWeeks)").font(.system(size: 20, weight: .heavy)).monospacedDigit()
                        .minimumScaleFactor(0.7)
                    Text("weeks").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                } else {
                    Text("\(summary.thisWeekDone)").font(.system(size: 22, weight: .heavy)).monospacedDigit()
                    Text("this week").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textSecondary)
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
            VStack(alignment: .leading, spacing: 12) {
                ForEach(lines) { line in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: symbol(line.kind))
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(color(line.kind).0)
                            .frame(width: 28, height: 28)
                            .background(color(line.kind).1, in: Circle())
                        Text("\(Text(line.title + ":").bold()) \(line.text)")
                            .font(Typo.subhead)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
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
        case .working: (Palette.green, Palette.greenTint)
        case .watch: (Palette.cautionText, Palette.cautionTint)
        case .next: (Palette.accent, Palette.blueTint)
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
                Text(insights.easyCaption).font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(insights.easyTone == .watch ? Palette.cautionText : Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Easy running grows the engine that carries you through 8 × 1 km. Keep your heart rate under \(insights.easyCapBPM), walking when you need to. Hard days stay hard.")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var chart: some View {
        let last = insights.easyWeeks.last
        let from = (insights.easyWeeks.first?.weekStart ?? .now).addingTimeInterval(-3.5 * 86_400)
        let to = (last?.weekStart ?? .now).addingTimeInterval(10.5 * 86_400)
        return Chart {
            RectangleMark(xStart: .value("From", from), xEnd: .value("To", to),
                          yStart: .value("Low", 75), yEnd: .value("High", 85))
                .foregroundStyle(Palette.tealTint)
                .annotation(position: .overlay, alignment: .leading) {
                    Text("Target 75–85%").font(.system(.caption2, weight: .bold)).foregroundStyle(Palette.tealText)
                        .padding(.leading, 6)
                }
            ForEach(insights.easyWeeks) { week in
                BarMark(x: .value("Week", week.weekStart, unit: .weekOfYear), y: .value("Easy", week.share * 100), width: .ratio(0.6))
                    .foregroundStyle(color(week.share))
                    .cornerRadius(5)
                    .annotation(position: .top) {
                        if week.id == last?.id {
                            Text(ProgressInsights.percent(week.share)).font(.system(.caption, weight: .heavy))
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
        share >= ProgressInsights.easyTarget ? Palette.teal : share < ProgressInsights.easyWatch ? Palette.caution : Palette.accent
    }
}

/// Connect Apple Health, for the cards that need it.
struct ConnectHealthRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconTile("heart.fill", color: .white, tint: Color(hex: 0xE5484D))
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
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let verdict = insights.fitnessVerdict {
                        Text(verdict + ".").font(.system(.subheadline, weight: .bold)).foregroundStyle(insights.fitnessTone.text)
                    }
                    Text(insights.fitnessCaption).font(Typo.subhead)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                if !insights.extraSignals.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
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
                    .foregroundStyle(Palette.recovery)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            if let last = points.last {
                PointMark(x: .value("Week", last.date), y: .value("bpm", last.value))
                    .foregroundStyle(Palette.recovery)
                    .symbolSize(90)
                    .annotation(position: .top, alignment: .trailing) {
                        Text("\(Int(last.value.rounded())) a minute").font(.system(.caption, weight: .heavy))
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
                Picker("Show", selection: Binding(get: { current }, set: { m in withAnimation(Motion.slide) { mode = m } })) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if current == .practice {
                Text(insights.practiceCaption).font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
                PracticeRadar(practice: insights.practice).frame(maxWidth: .infinity)
                if !summary.hasStationData {
                    Text("Add a 5 km time below and this card can also show estimated time per station against your goal.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                let focus = summary.focus.map { summary.stations[$0].name }
                Text(focus.map { "\($0) is your biggest gap to goal pace. Your plan works on it next." }
                     ?? "Every station is on goal pace. Keep it there.")
                    .font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
                StationRadar(stations: summary.stations, selected: selected ?? summary.focus ?? 0) { i in
                    withAnimation(Motion.pop) { selected = i }
                }
                .frame(maxWidth: .infinity)
                if let station = summary.stations[safe: selected ?? summary.focus ?? 0] {
                    StationDetail(station: station, isFocus: station.index == summary.focus,
                                  support: station.index == summary.focus ? summary.support : [])
                        .id(station.index)
                        .transition(.opacity)
                }
                Text("Estimated from your running until you log real station times.")
                    .font(Typo.caption2).foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// Eight spokes in race order; the teal shape reaches out with sessions done.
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
                    RadarPolygon(values: levels).fill(Palette.teal.opacity(0.22))
                    RadarPolygon(values: levels).stroke(Palette.teal, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                }
                .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                .opacity(shown ? 1 : 0)
            }
            .frame(width: radius * 2, height: radius * 2)
            .position(center)

            ForEach(practice) { p in
                let l = RadarPolygon.point(p.index, count: 8, radius: radius + (p.index % 2 == 0 ? 18 : 28), center: center)
                Text(p.sessions > 0 ? "\(StationRadar.short[p.index]) · \(p.sessions)" : StationRadar.short[p.index])
                    .font(.system(.caption2, weight: p.sessions > 0 ? .bold : .semibold))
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
            withAnimation(reduceMotion ? Motion.reduced : .spring(response: 0.52, dampingFraction: 0.7).delay(0.2)) { shown = true }
        }
    }
}

// MARK: - Streak (B + C)

struct StreakCard: View {
    let insights: ProgressInsights
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        SectionCard(title: "Streak") {
            Text(insights.streakCaption).font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
            if !insights.bars.isEmpty {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(insights.bars) { bar in
                        VStack(spacing: 4) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(bar.isFuture ? Color.clear : Palette.blueTint)
                                    .overlay {
                                        if bar.isFuture || bar.isCurrent {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(bar.isCurrent ? Palette.accent : Palette.separator,
                                                              style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                                        }
                                    }
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(bar.onPlan ? Palette.accent : Palette.accent.opacity(0.55))
                                    .frame(height: 56 * (drawn ? bar.fraction : 0))
                            }
                            .frame(height: 56)
                            Text("Wk \(bar.number)").font(.system(.caption2, weight: bar.isCurrent ? .bold : .regular))
                                .foregroundStyle(bar.isCurrent ? Palette.accentText : Palette.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Week \(bar.number)")
                        .accessibilityValue(bar.isFuture ? "Coming up" : "\(bar.done) of \(bar.planned) sessions")
                    }
                    Image(systemName: insights.streakBadgeEarned ? "rosette" : "lock.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(insights.streakBadgeEarned ? Palette.teal : Palette.rest)
                        .frame(width: 40, height: 40)
                        .background(insights.streakBadgeEarned ? Palette.tealTint : Palette.restTint, in: Circle())
                        .padding(.bottom, 20)
                        .accessibilityLabel(insights.streakBadgeEarned ? "4-week streak badge earned" : "4-week streak badge, locked")
                }
            }
        } accessory: {
            Text(insights.streakTitle).font(.system(.footnote, weight: .bold)).foregroundStyle(Palette.accentText)
        }
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : Motion.draw.delay(0.25)) { drawn = true }
        }
    }
}

// MARK: - Predicted finish (C)

struct PredictionCard: View {
    let summary: ProgressSummary
    let insights: ProgressInsights
    var sample = false
    @State private var entering = false

    var body: some View {
        Card(background: summary.predictedSeconds == nil ? Palette.simTint : Palette.card) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Predicted finish").font(Typo.headline).accessibilityAddTraits(.isHeader)
                if let predicted = summary.predictedSeconds {
                    Text(RaceTime.format(predicted)).font(.system(size: 34, weight: .heavy)).monospacedDigit()
                    if let goal = summary.goalSeconds {
                        Text(predicted <= goal ? "Under your \(RaceTime.format(goal)) goal. Keep it there."
                                               : "\(Pace.format(predicted - goal)) to find for your \(RaceTime.format(goal)) goal.")
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(predicted <= goal ? Palette.greenText : Palette.textPrimary)
                    }
                    HStack {
                        Text(insights.fiveKmSeconds.map { "From your 5 km time of \(Pace.format($0))." }
                             ?? "From the running time in your plan.")
                            .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        Spacer(minLength: 8)
                        if !sample {
                            Button("Update 5 km Time") { entering = true }
                                .font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.accentText)
                        }
                    }
                } else {
                    Text("Locked until we know your running speed. One 5 km time unlocks your finish estimate and station times against your goal.")
                        .font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
                    Text("Not sure? Run 5 km at a steady, hard-but-even effort and use that time.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Enter 5 km Time") { entering = true }
                        .buttonStyle(PrimaryButtonStyle(background: Palette.sim, foreground: .white))
                        .disabled(sample)
                }
            }
        }
        .sheet(isPresented: $entering) { FiveKSheet(current: insights.fiveKmSeconds) }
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
            VStack(alignment: .leading, spacing: 16) {
                Text("Your recent 5 km time").font(.system(.title2, weight: .heavy))
                Text("We use it to predict your finish and set your run paces. Your sessions stay the same.")
                    .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 0) {
                    Picker("Minutes", selection: $minutes) {
                        ForEach(12...90, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .fiveKPickerStyle()
                    Picker("Seconds", selection: $seconds) {
                        ForEach(0..<60, id: \.self) { Text(String(format: "%02d sec", $0)).tag($0) }
                    }
                    .fiveKPickerStyle()
                }
                .frame(height: 170)
                Text("That's \(Pace.format((minutes * 60 + seconds) / 5)) per km.")
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                if let failed {
                    Label(failed, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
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
            .padding(20)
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
