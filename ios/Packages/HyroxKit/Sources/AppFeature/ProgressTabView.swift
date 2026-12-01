import DesignSystem
import HyroxCore
import SwiftUI

/// Progress (concept F, picked by Prakhar 2026-11-29). Every section is its
/// own card, top to bottom: last 12 weeks (calendar and streak), progress
/// (this week, predicted finish, plan week), stations (radar and the biggest
/// gap), goals, engine (Apple Health), badges, training partners, history.
/// Pull down to refresh.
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
        let summary = ProgressSummary.sample(app.sample)
        return Screen(title: "Progress") {
            Pill("Sample")
        } content: {
            ProgressCards(summary: summary)
            MakeItMineButton(compact: false).frame(maxWidth: .infinity)
        }
        .refreshable { await app.health.refresh(force: true) }
    }

    // MARK: Live

    private func live(_ plan: PlanTree) -> some View {
        let summary = ProgressSummary.make(plan: plan, logs: app.plans.history)
        return Screen(title: "Progress", eyebrow: plan.name) {
            EmptyView()
        } content: {
            ProgressCards(summary: summary)
            PartnersCard()
            HistoryCard(plan: plan, logs: app.plans.history, pending: app.plans.pendingLogs.count)
        }
        .refreshable {
            await app.plans.refresh()
            await app.health.logMatchedWorkouts(app.plans, force: true)
            await app.plans.refreshHistory()
            await app.health.refresh(force: true)
            await app.social.refresh()
        }
        .task {
            await app.plans.refreshHistory()
            if app.social.isAvailable, !app.social.hasLoaded { await app.social.refresh() }
        }
    }
}

/// The cards both the sample and a real plan show, in Prakhar's order.
struct ProgressCards: View {
    let summary: ProgressSummary

    var body: some View {
        CalendarCard(summary: summary).riseIn()
        ProgressCard(summary: summary).popIn(delay: 0.05)
        StationsCard(summary: summary).riseIn(delay: 0.1)
        if !summary.goals.isEmpty { GoalsCard(goals: summary.goals).riseIn(delay: 0.15) }
        FitnessSection()
        BadgesCard(badges: summary.badges).riseIn(delay: 0.2)
    }
}

// MARK: - Section card

/// A white card with its title inside, the building block of this screen.
struct SectionCard<Content: View, Accessory: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(title: String, detail: String? = nil,
         @ViewBuilder content: () -> Content,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(Typo.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if let detail {
                        Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                    accessory
                }
                content
            }
        }
    }
}

// MARK: - Last 12 weeks

struct CalendarCard: View {
    let summary: ProgressSummary

    var body: some View {
        SectionCard(title: "Last 12 weeks") {
            HStack(spacing: 4) {
                ForEach(Array(summary.weeks.enumerated()), id: \.element.id) { i, week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { d in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Self.color(week.days[safe: d] ?? ProgressSummary.Mark.none))
                                .frame(height: 16)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .popIn(delay: 0.1 + Double(i) * 0.03)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(summary.sessionsLogged) sessions in the last 12 weeks"
                + (summary.streakWeeks > 0 ? ", \(summary.streakWeeks)-week streak" : ""))
            HStack(spacing: 10) {
                legend("Run", .run)
                legend("Strength", .strength)
                legend("Stations", .stations)
                Spacer(minLength: 4)
                Text("\(summary.sessionsLogged) sessions").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
            }
            .accessibilityHidden(true)
        } accessory: {
            if summary.streakWeeks > 0 {
                Pill("\(summary.streakWeeks)-week streak", foreground: Palette.accentText, background: Palette.blueTint)
                    .popIn(delay: 0.5)
            }
        }
    }

    private func legend(_ label: String, _ mark: ProgressSummary.Mark) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(Self.color(mark)).frame(width: 10, height: 10)
            Text(label).font(Typo.caption2).foregroundStyle(Palette.textSecondary)
        }
    }

    static func color(_ mark: ProgressSummary.Mark) -> Color {
        switch mark {
        case .run: TrainingKind.run.color
        case .strength: TrainingKind.strength.color
        case .stations: TrainingKind.stations.color
        case .recovery: TrainingKind.recovery.color
        case .none: Palette.fill
        case .future: Palette.background
        }
    }
}

// MARK: - Progress

struct ProgressCard: View {
    let summary: ProgressSummary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    private var weekFraction: Double {
        guard summary.thisWeekPlanned > 0 else { return summary.thisWeekDone > 0 ? 1 : 0 }
        return min(1, Double(summary.thisWeekDone) / Double(summary.thisWeekPlanned))
    }

    private var planFraction: Double {
        guard let n = summary.planWeek, summary.planWeeks > 0 else { return 0 }
        return min(1, Double(n) / Double(summary.planWeeks))
    }

    var body: some View {
        GradientCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Progress").font(Typo.headline).accessibilityAddTraits(.isHeader)
                HStack(spacing: 14) {
                    ring.frame(width: 84, height: 84)
                    VStack(alignment: .leading, spacing: 2) {
                        if let predicted = summary.predictedSeconds {
                            Text("Predicted finish").font(.system(.footnote, weight: .semibold))
                                .foregroundStyle(Palette.onGradientSecondary)
                            Text(RaceTime.format(predicted)).font(.system(size: 30, weight: .heavy)).monospacedDigit()
                            if let goal = summary.goalSeconds {
                                Text(predicted <= goal ? "Under your \(RaceTime.format(goal)) goal"
                                                       : "\(Pace.format(predicted - goal)) to your \(RaceTime.format(goal)) goal")
                                    .font(Typo.caption).foregroundStyle(Palette.onGradientSecondary)
                            }
                        } else {
                            Text("This week").font(.system(.footnote, weight: .semibold))
                                .foregroundStyle(Palette.onGradientSecondary)
                            Text("\(summary.thisWeekDone) of \(summary.thisWeekPlanned) sessions")
                                .font(.system(.title3, weight: .heavy))
                            Text("Add a 5 km time in Profile to see your predicted finish.")
                                .font(Typo.caption).foregroundStyle(Palette.onGradientSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if let n = summary.planWeek, summary.planWeeks > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.25))
                                Capsule().fill(.white).frame(width: geo.size.width * (drawn ? planFraction : 0))
                            }
                        }
                        .frame(height: 10)
                        HStack {
                            Text("Week \(n) of \(summary.planWeeks)")
                            Spacer()
                            if let w = summary.weeksToRace {
                                Text(w == 0 ? "Race week" : "Race in \(w) \(w == 1 ? "week" : "weeks")")
                            }
                        }
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(Palette.onGradientSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : Motion.draw.delay(0.2)) { drawn = true }
        }
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.25), lineWidth: 10)
            Circle()
                .trim(from: 0, to: drawn ? weekFraction : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(summary.thisWeekPlanned > 0 ? "\(summary.thisWeekDone)/\(summary.thisWeekPlanned)" : "\(summary.thisWeekDone)")
                    .font(.system(size: 20, weight: .heavy)).monospacedDigit()
                Text("this week").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.onGradientSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.thisWeekPlanned > 0
            ? "\(summary.thisWeekDone) of \(summary.thisWeekPlanned) sessions done this week"
            : "\(summary.thisWeekDone) sessions this week")
    }
}

// MARK: - Stations

struct StationsCard: View {
    let summary: ProgressSummary
    @State private var selected: Int?

    private var current: Int { selected ?? summary.focus ?? 0 }

    var body: some View {
        SectionCard(title: "Stations",
                    detail: summary.hasStationData ? "\(summary.stationsOnPace) of 8 on goal pace" : nil) {
            if summary.hasStationData {
                StationRadar(stations: summary.stations, selected: current) { i in
                    withAnimation(Motion.pop) { selected = i }
                }
                .frame(maxWidth: .infinity)
                HStack(spacing: 14) {
                    HStack(spacing: 5) {
                        Capsule().fill(Palette.teal).frame(width: 14, height: 3)
                        Text("You").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                    }
                    HStack(spacing: 5) {
                        Capsule().stroke(Palette.green, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).frame(width: 14, height: 2)
                        Text("Goal pace").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    Text("Tap a station").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                }
                .accessibilityHidden(true)
                if let station = summary.stations[safe: current] {
                    Divider().padding(.vertical, 2)
                    StationDetail(station: station, isFocus: current == summary.focus,
                                  support: current == summary.focus ? summary.support : [])
                        .id(current)
                        .transition(.opacity)
                }
            } else {
                HStack(spacing: 12) {
                    IconTile("stopwatch", color: Palette.sim, tint: Palette.simTint)
                    Text("Add a 5 km time or past race splits in Profile to map your eight stations against goal pace.")
                        .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                }
            }
        }
    }
}

/// Eight spokes in race order. The teal shape is you; the dashed green ring
/// is goal pace, so a point inside it is behind.
struct StationRadar: View {
    let stations: [ProgressSummary.Station]
    let selected: Int
    let onSelect: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    static let short = ["SkiErg", "Sled push", "Sled pull", "Burpees", "Row", "Carry", "Lunges", "Wall balls"]
    private let size = CGSize(width: 330, height: 290)
    private let radius: CGFloat = 100
    /// Score 0.5 (twice as slow as goal) sits at the middle, 1.15 at the rim.
    private static let low = 0.5, high = 1.15
    static var goalLevel: Double { (1 - low) / (high - low) }

    static func level(_ score: Double?) -> Double {
        guard let score else { return 0.04 }
        return min(1, max(0.04, (score - low) / (high - low)))
    }

    private var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    var body: some View {
        let levels = stations.map { Self.level($0.score) }
        ZStack {
            Group {
                RadarPolygon(values: Array(repeating: 1, count: 8)).fill(Palette.background)
                ForEach([1.0, 0.66, 0.33], id: \.self) { v in
                    RadarPolygon(values: Array(repeating: v, count: 8)).stroke(Palette.fill, lineWidth: 1.5)
                }
                Spokes().stroke(Palette.fill, lineWidth: 1.5)
                RadarPolygon(values: Array(repeating: Self.goalLevel, count: 8))
                    .stroke(Palette.green, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                Group {
                    RadarPolygon(values: levels).fill(Palette.teal.opacity(0.22))
                    RadarPolygon(values: levels).stroke(Palette.teal, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                }
                .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                .opacity(shown ? 1 : 0)
            }
            .frame(width: radius * 2, height: radius * 2)
            .position(center)
            .accessibilityHidden(true)

            ForEach(stations) { s in
                let p = RadarPolygon.point(s.index, count: 8, radius: radius * (shown ? levels[s.index] : levels[s.index] * 0.6), center: center)
                let isSelected = s.index == selected
                Circle()
                    .fill(s.onPace ? Palette.stations[s.index] : Palette.card)
                    .overlay(Circle().stroke(s.onPace ? .clear : Palette.warning, lineWidth: 2.5))
                    .frame(width: isSelected ? 14 : 9, height: isSelected ? 14 : 9)
                    .position(p)
                    .opacity(shown ? 1 : 0)
                    .accessibilityHidden(true)

                let l = RadarPolygon.point(s.index, count: 8, radius: radius + (s.index % 2 == 0 ? 20 : 30), center: center)
                Button { onSelect(s.index) } label: {
                    Text(Self.short[safe: s.index] ?? s.name)
                        .font(.system(.caption2, weight: isSelected ? .bold : .semibold))
                        .foregroundStyle(s.onPace ? (isSelected ? Palette.textPrimary : Palette.textSecondary) : Palette.warning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(isSelected ? Palette.blueTint : .clear, in: Capsule())
                        .frame(width: 84, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(l)
                .accessibilityLabel(s.name)
                .accessibilityValue(s.score == nil ? "No target yet" : (s.onPace ? "On goal pace" : "\(Pace.format(s.gapSeconds ?? 0)) behind"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : .spring(response: 0.52, dampingFraction: 0.7).delay(0.2)) { shown = true }
        }
    }
}

struct RadarPolygon: Shape {
    var values: [Double]

    static func point(_ i: Int, count: Int, radius: CGFloat, center: CGPoint) -> CGPoint {
        let angle = Double(i) / Double(count) * 2 * Double.pi
        return CGPoint(x: center.x + radius * CGFloat(sin(angle)), y: center.y - radius * CGFloat(cos(angle)))
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var path = Path()
        for (i, v) in values.enumerated() {
            let p = Self.point(i, count: values.count, radius: r * v, center: c)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

private struct Spokes: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var path = Path()
        for i in 0..<8 {
            path.move(to: c)
            path.addLine(to: RadarPolygon.point(i, count: 8, radius: r, center: c))
        }
        return path
    }
}

/// The selected station: its number, predicted vs goal, and, for the biggest
/// gap, the planned work for it in the next two weeks.
struct StationDetail: View {
    let station: ProgressSummary.Station
    let isFocus: Bool
    let support: [ProgressSummary.Support]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("\(station.index + 1)").font(.system(size: 16, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Palette.stations[station.index], in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    if isFocus {
                        Text("Biggest gap").font(.system(.caption, weight: .bold)).foregroundStyle(Palette.sim)
                    }
                    Text(station.name).font(Typo.headline)
                    if let p = station.predictedSeconds, let t = station.targetSeconds {
                        Text("Predicted \(Pace.format(p)) · goal \(Pace.format(t))")
                            .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                Spacer(minLength: 4)
                if station.score != nil {
                    if station.onPace {
                        Pill("On pace", symbol: "checkmark", foreground: Palette.greenText, background: Palette.greenTint)
                    } else {
                        Text("+\(Pace.format(station.gapSeconds ?? 0))")
                            .font(.system(.footnote, weight: .bold))
                            .foregroundStyle(Palette.warning)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 26)
                            .overlay(Capsule().stroke(Palette.warningBorder, lineWidth: 1))
                    }
                }
            }
            .accessibilityElement(children: .combine)
            if isFocus {
                if support.isEmpty {
                    Text("Nothing for this station in the next two weeks.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                } else {
                    Text("Coming up in your plan").font(.system(.caption, weight: .bold)).foregroundStyle(Palette.textSecondary)
                    FlowLayout(spacing: 6) {
                        ForEach(support) { s in
                            Pill("\(s.label) · \(s.day.weekdayShort())", foreground: Palette.tealText, background: Palette.tealTint)
                        }
                    }
                }
            }
        }
    }
}

/// Lays chips out in rows, wrapping to the next line when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

// MARK: - Goals

struct GoalsCard: View {
    let goals: [ProgressSummary.Goal]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        SectionCard(title: "Goals") {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(goals) { goal in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(goal.title).font(.system(.subheadline, weight: .semibold))
                            Spacer(minLength: 8)
                            Text(goal.detail).font(.system(.footnote, weight: goal.done ? .semibold : .regular))
                                .foregroundStyle(goal.done ? Palette.greenText : Palette.textSecondary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Palette.fill)
                                Capsule().fill(goal.done ? Palette.green : goal.kind.color)
                                    .frame(width: geo.size.width * (drawn ? goal.fraction : 0))
                            }
                        }
                        .frame(height: 10)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? Motion.reduced : Motion.draw.delay(0.3)) { drawn = true }
        }
    }
}

// MARK: - Badges

struct BadgesCard: View {
    let badges: [ProgressSummary.Badge]
    private let colors: [(Color, Color)] = [
        (Palette.accent, Palette.blueTint), (Palette.teal, Palette.tealTint), (Palette.sim, Palette.simTint),
        (Palette.green, Palette.greenTint), (Palette.recovery, Palette.recoveryTint),
    ]

    var body: some View {
        SectionCard(title: "Badges", detail: "\(badges.filter(\.earned).count) of \(badges.count)") {
            HStack(alignment: .top, spacing: 4) {
                ForEach(Array(badges.enumerated()), id: \.element.id) { i, badge in
                    let (color, tint) = colors[i % colors.count]
                    VStack(spacing: 6) {
                        Image(systemName: badge.earned ? badge.symbol : "lock.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(badge.earned ? color : Palette.rest)
                            .frame(width: 46, height: 46)
                            .background(badge.earned ? tint : Palette.restTint, in: Circle())
                        Text(badge.title)
                            .font(.system(.caption2, weight: .semibold))
                            .foregroundStyle(badge.earned ? Palette.textPrimary : Palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .popIn(delay: 0.3 + Double(i) * 0.05)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(badge.title), \(badge.earned ? "earned" : "not earned yet")")
                }
            }
        }
    }
}

// MARK: - Training partners

/// Mutual follows and how their week is going. Hidden until there is one.
struct PartnersCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let partners = app.social.partners
        if !partners.isEmpty {
            SectionCard(title: "Training partners") {
                VStack(spacing: 10) {
                    ForEach(partners.prefix(3)) { person in
                        HStack(spacing: 10) {
                            PersonAvatar(person: person, size: 36)
                            Text(person.name).font(.system(.subheadline, weight: .semibold))
                            Spacer(minLength: 8)
                            if let week = app.social.weeks[person.id], week.planned > 0 {
                                Text("\(week.done) of \(week.planned) this week")
                                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .riseIn(delay: 0.25)
        }
    }
}

// MARK: - History

/// Every logged workout, newest first. Shows the latest few until expanded.
struct HistoryCard: View {
    let plan: PlanTree?
    let logs: [WorkoutLog]
    var pending = 0
    @State private var expanded = false

    var body: some View {
        SectionCard(title: "History",
                    detail: logs.isEmpty ? nil : "\(logs.filter { $0.status != .skipped }.count) workouts") {
            if pending > 0 {
                Pill("\(pending) waiting to sync", symbol: "icloud.and.arrow.up", foreground: Palette.accentText, background: Palette.blueTint)
            }
            if logs.isEmpty {
                HStack(spacing: 12) {
                    IconTile("clock.arrow.circlepath", color: Palette.accent, tint: Palette.blueTint)
                    Text("Workouts you log show up here. Start today's session from Today.")
                        .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                }
            } else {
                VStack(spacing: 12) {
                    ForEach(Array(logs.prefix(expanded ? 60 : 5).enumerated()), id: \.element.id) { i, log in
                        row(log).riseIn(min(i, 10))
                    }
                }
                if logs.count > 5 {
                    Button(expanded ? "Show Less" : "Show All") {
                        withAnimation(Motion.slide) { expanded.toggle() }
                    }
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Palette.accentText)
                }
            }
        }
        .riseIn(delay: 0.3)
    }

    private func row(_ log: WorkoutLog) -> some View {
        let session = plan?.weeks.flatMap(\.sessions).first { $0.id == log.sessionId }
        let kind = session?.kind ?? TrainingKind(rawValue: log.kind) ?? .run
        return HStack(spacing: 12) {
            KindBadge(kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(session?.title ?? kind.label).font(.system(.callout, weight: .semibold))
                Text(subtitle(log)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 4)
            if log.status == .completed {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green)
                    .accessibilityLabel("Done")
            }
        }
        .accessibilityElement(children: .combine)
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
