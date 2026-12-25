import DesignSystem
import HyroxCore
import SwiftUI

/// Progress (B + C revamp, Prakhar 2026-12-06). Each card leads with what it
/// means and what to do: race readiness (three pillars), this week in three
/// lines, the training load, the latest workouts, easy running, stations, fitness signal,
/// streak, then badges and training partners. Pull down to refresh.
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
        return Screen(title: "Progress", compact: true) {
            HeroChip("Sample")
        } top: {
            ProgressTop(summary: summary, insights: .sample(summary), sample: true).riseIn()
        } content: {
            ProgressCards(summary: summary, insights: .sample(summary), sample: true)
            MakeItMineButton(compact: false).frame(maxWidth: .infinity)
        }
        .refreshable { await app.health.refresh(force: true) }
    }

    // MARK: Live

    private func live(_ plan: PlanTree) -> some View {
        let summary = ProgressSummary.make(plan: plan, logs: app.plans.history)
        let insights = ProgressInsights.make(summary: summary, plan: plan, logs: app.plans.history,
                                             fitness: app.health.snapshot)
        let load = TrainingLoad.make(plan: plan, logs: app.plans.history, zones: app.health.snapshot?.workoutZones ?? [])
        return Screen(title: "Progress", compact: true, eyebrow: "Progress · \(plan.name)") {
            EmptyView()
        } top: {
            ProgressTop(summary: summary, insights: insights).riseIn()
        } content: {
            ProgressCards(summary: summary, insights: insights, load: load.isEmpty ? nil : load,
                          history: HistoryCard(plan: plan, logs: app.plans.history + app.plans.olderHistory, pending: app.plans.pendingLogs))
            PartnersCard().padding(.top, Metrics.space5)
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

/// The cards both the sample and a real plan show, in the B + C order.
struct ProgressCards: View {
    let summary: ProgressSummary
    let insights: ProgressInsights
    var load: TrainingLoad?
    var sample = false
    var history: HistoryCard?

    var body: some View {
        // Sections sit on the page, so the space between them does the
        // separating.
        VStack(alignment: .leading, spacing: Metrics.space8) {
            ReadinessCard(summary: summary, insights: insights).riseIn(1)
            ThisWeekCard(lines: insights.lines).riseIn(2)
            if let load { TrainingLoadCard(load: load, insights: insights).riseIn(3) }
            history
            EasyRunningCard(insights: insights, sample: sample).riseIn(3)
            StationsInsightCard(summary: summary, insights: insights).riseIn(4)
            FitnessSignalCard(insights: insights, sample: sample).riseIn(5)
            StreakCard(insights: insights).riseIn(6)
            BadgesCard(badges: summary.badges).riseIn(7)
        }
    }
}

// MARK: - Section card

/// A section on the page with its title, the building block of this screen.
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
            VStack(alignment: .leading, spacing: Metrics.space3) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.space2) {
                    Text(title).font(Typo.title).accessibilityAddTraits(.isHeader)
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

/// Eight spokes in race order. The filled shape is you; the dashed grey ring
/// is goal pace, so a point inside it is behind.
struct StationRadar: View {
    let stations: [ProgressSummary.Station]
    let selected: Int
    let onSelect: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    static let short = ["SkiErg", "Sled push", "Sled pull", "Burpees", "Row", "Carry", "Lunges", "Wall balls"]
    private let size = CGSize(width: 330, height: 290)
    private let radius: CGFloat = 92
    /// Score 0.5 (twice as slow as goal) sits at the middle, 1.15 at the rim.
    private static let low = 0.5, high = 1.15
    static var goalLevel: Double { (1 - low) / (high - low) }

    /// The labels beside the chart are wide, so they sit further out.
    static func labelGap(_ i: Int) -> CGFloat { i == 2 || i == 6 ? 40 : i % 2 == 0 ? 20 : 30 }

    static func level(_ score: Double?) -> Double {
        guard let score else { return 0.04 }
        return min(1, max(0.04, (score - low) / (high - low)))
    }

    private var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    var body: some View {
        let levels = stations.map { Self.level($0.score) }
        ZStack {
            Group {
                RadarPolygon(values: Array(repeating: 1, count: 8)).fill(Palette.surface2)
                ForEach([1.0, 0.66, 0.33], id: \.self) { v in
                    RadarPolygon(values: Array(repeating: v, count: 8)).stroke(Palette.fill, lineWidth: 1.5)
                }
                Spokes().stroke(Palette.fill, lineWidth: 1.5)
                RadarPolygon(values: Array(repeating: Self.goalLevel, count: 8))
                    .stroke(Palette.rest, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                Group {
                    RadarPolygon(values: levels).fill(ScreenColor.progress.accent.opacity(0.18))
                    RadarPolygon(values: levels).stroke(ScreenColor.progress.accent, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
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
                    .fill(s.onPace ? ScreenColor.progress.accent : Palette.card)
                    .overlay(Circle().stroke(s.onPace ? .clear : Palette.danger, lineWidth: 2.5))
                    .frame(width: isSelected ? 14 : 9, height: isSelected ? 14 : 9)
                    .position(p)
                    .opacity(shown ? 1 : 0)
                    .accessibilityHidden(true)

                let l = RadarPolygon.point(s.index, count: 8, radius: radius + Self.labelGap(s.index), center: center)
                Button { onSelect(s.index) } label: {
                    Text(Self.short[safe: s.index] ?? s.name)
                        .font(Typo.caption)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(s.onPace ? (isSelected ? Palette.textPrimary : Palette.textSecondary) : Palette.danger)
                        .padding(.horizontal, Metrics.space2)
                        .padding(.vertical, Metrics.space1)
                        .background(isSelected ? ScreenColor.progress.tint : .clear, in: Capsule())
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
            withAnimation(reduceMotion ? Motion.reduced : Motion.bouncy.delay(0.2)) { shown = true }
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
        VStack(alignment: .leading, spacing: Metrics.space3) {
            HStack(spacing: Metrics.space3) {
                IconTile(Glyph.stations[station.index], size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    if isFocus {
                        Text("Biggest gap").font(Typo.caption).foregroundStyle(Palette.textSecondary)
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
                        Pill("On pace", symbol: "checkmark", foreground: Palette.textPrimary, background: Palette.fill)
                    } else {
                        Text("+\(Pace.format(station.gapSeconds ?? 0))")
                            .font(Typo.caption)
                            .foregroundStyle(Palette.danger)
                            .padding(.horizontal, Metrics.space3)
                            .frame(minHeight: 26)
                            .overlay(Capsule().stroke(Palette.dangerBorder, lineWidth: 1))
                    }
                }
            }
            .accessibilityElement(children: .combine)
            if isFocus {
                if support.isEmpty {
                    Text("Nothing for this station in the next two weeks.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                } else {
                    Text("Coming up in your plan").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    FlowLayout(spacing: Metrics.space2) {
                        ForEach(support) { s in
                            Pill("\(s.label) · \(s.day.weekdayShort())", foreground: Palette.textPrimary, background: Palette.fill)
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

// MARK: - Badges

private struct BadgeTile: View {
    let badge: ProgressSummary.Badge

    var body: some View {
        if !badge.earned {
            IconTile(symbol: "lock.fill", size: 40, quiet: true)
        } else {
            switch badge.id {
            case "first": IconTile(.run, size: 40)
            case "stations": IconTile(.racePrep, size: 40)
            case "streak": IconTile(.plan, size: 40)
            case "phase": IconTile(symbol: "star.fill", size: 40)
            default: IconTile(symbol: "trophy.fill", size: 40)
            }
        }
    }
}

struct BadgesCard: View {
    let badges: [ProgressSummary.Badge]
    var body: some View {
        SectionCard(title: "Badges", detail: "\(badges.filter(\.earned).count) of \(badges.count)") {
            HStack(alignment: .top, spacing: Metrics.space1) {
                ForEach(Array(badges.enumerated()), id: \.element.id) { i, badge in
                    VStack(spacing: Metrics.space2) {
                        BadgeTile(badge: badge)
                        Text(badge.title)
                            .font(Typo.caption)
                            .foregroundStyle(badge.earned ? Palette.textPrimary : Palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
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
                VStack(spacing: Metrics.space3) {
                    ForEach(partners.prefix(3)) { person in
                        HStack(spacing: Metrics.space3) {
                            PersonAvatar(person: person, size: 36)
                            Text(person.name).font(Typo.subheadStrong)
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

/// Every logged workout, newest first. Shows the latest three until
/// expanded. A tap opens one in place.
struct HistoryCard: View {
    let plan: PlanTree?
    let logs: [WorkoutLog]
    let pending: [PlanStore.PendingLog]
    @Environment(AppModel.self) private var app
    @State private var expanded = false
    @State private var opened: UUID?
    @State private var deleting: WorkoutLog?

    init(plan: PlanTree?, logs: [WorkoutLog], pending: [PlanStore.PendingLog] = []) {
        self.plan = plan
        self.logs = logs
        self.pending = pending
    }

    var body: some View {
        SectionCard(title: "History",
                    detail: logs.isEmpty ? nil : counted(logs.filter { $0.status != .skipped }.count, "workout")) {
            if waiting > 0 {
                Pill("\(waiting) waiting to sync", symbol: "icloud.and.arrow.up", foreground: ScreenColor.progress.text, background: ScreenColor.progress.tint)
            }
            ForEach(pending.filter { $0.problem != nil }, id: \.key) { refused($0) }
            if !logs.isEmpty, let message = app.plans.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
            }
            if logs.isEmpty {
                HStack(spacing: Metrics.space3) {
                    IconTile(symbol: "clock.arrow.circlepath")
                    Text("Workouts you log show up here. Start today's session from Today.")
                        .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                }
            } else {
                LazyVStack(spacing: Metrics.space3) {
                    ForEach(Array(logs.prefix(expanded ? logs.count : Self.latest).enumerated()), id: \.element.id) { i, log in
                        HStack(alignment: .top, spacing: 0) {
                            row(log)
                            actions(log)
                        }
                        .riseIn(min(i, 10))
                    }
                }
                if expanded || logs.count <= Self.latest, !app.plans.reachedFirstWorkout {
                    Button(app.plans.isLoadingOlder ? "Loading" : "Show Older Workouts") {
                        expanded = true
                        Task { await app.plans.loadOlderHistory() }
                    }
                    .font(Typo.subheadStrong)
                    .foregroundStyle(ScreenColor.progress.text)
                    .disabled(app.plans.isLoadingOlder)
                }
                if logs.count > Self.latest {
                    Button(expanded ? "Show Less" : "Show All") {
                        withAnimation(Motion.smooth) { expanded.toggle() }
                    }
                    .font(Typo.subheadStrong)
                    .foregroundStyle(ScreenColor.progress.text)
                }
            }
        }
        .riseIn(delay: 0.12)
        .confirmationDialog("Delete this workout?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { log in
            Button("Delete Workout", role: .destructive) { Task { await app.plans.deleteLog(log) } }
            Button("Cancel", role: .cancel) {}
        } message: { log in
            Text(log.isImported
                 ? "It's removed from your history, your progress and your followers' feed. It can't be undone. The workout stays in Apple Health and won't be imported again."
                 : "It's removed from your history, your progress and your followers' feed. It can't be undone.")
        }
    }

    /// Delete a workout, or choose whether followers see it.
    private func actions(_ log: WorkoutLog) -> some View {
        Menu {
            if case .signedIn = app.auth.state, let shown = log.followersSee, log.status != .skipped {
                Button(shown ? "Hide From Followers" : "Show to Followers", systemImage: shown ? "eye.slash" : "eye") {
                    Task { await app.plans.shareLog(log, on: !shown) }
                }
                // With sharing off for all workouts, one can't be shown.
                .disabled(!shown && !app.profile.shares(\.workouts))
            }
            Button("Delete Workout", systemImage: "trash", role: .destructive) { deleting = log }
        } label: {
            Image(systemName: "ellipsis").font(Typo.subheadStrong).foregroundStyle(Palette.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(app.plans.changingLog != nil)
        .accessibilityLabel("Workout options")
    }

    private static let latest = 3

    private var waiting: Int { pending.filter { $0.problem == nil }.count }

    /// A workout the server won't save: say why, and let the person remove it.
    private func refused(_ log: PlanStore.PendingLog) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Label("The workout from \(log.request.completedAt.formatted(.dateTime.month(.abbreviated).day())) couldn't be saved. \(log.problem ?? "")",
                  systemImage: "exclamationmark.triangle.fill")
                .font(Typo.caption).foregroundStyle(Palette.danger)
            Button("Remove It", role: .destructive) { app.plans.removePendingLog(log.key) }
                .font(Typo.subheadStrong).foregroundStyle(Palette.danger)
        }
    }

    private func row(_ log: WorkoutLog) -> some View {
        let session = plan?.weeks.flatMap(\.sessions).first { $0.id == log.sessionId }
        let kind = session?.kind ?? TrainingKind(rawValue: log.kind) ?? .run
        let isOpen = opened == log.id
        return VStack(alignment: .leading, spacing: Metrics.space3) {
            Button {
                withAnimation(Motion.smooth) { opened = isOpen ? nil : log.id }
            } label: {
                HStack(spacing: Metrics.space3) {
                    KindBadge(kind)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session?.title ?? kind.label).font(Typo.headline)
                        Text(subtitle(log)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                    Spacer(minLength: 4)
                    if log.status == .completed {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(ScreenColor.progress.text)
                            .accessibilityLabel("Done")
                    }
                    Image(systemName: "chevron.down").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(isOpen ? "Closes the details" : "Shows the details")
            .accessibilityIdentifier("historyRow")
            if isOpen { details(log, session: session).transition(.opacity) }
        }
    }

    private func details(_ log: WorkoutLog, session: PlannedSession?) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            fact("Finished", log.completedAt.formatted(date: .complete, time: .shortened))
            if let minutes = log.durationMinutes {
                fact("Time", session.map { "\(counted(minutes, "minute")), \($0.targetMinutes) planned" } ?? counted(minutes, "minute"))
            }
            if let level = log.rpe { fact("Effort", "\(Effort.word(level)), \(level) of 10") }
            if log.painFlag { fact("Pain", "You noted pain or an injury") }
            if let notes = log.notes, !notes.isEmpty { fact("Note", notes) }
            if let blocks = session?.blocks, !blocks.isEmpty {
                fact("Planned", blocks.map(\.label).joined(separator: ", "))
            }
        }
        .padding(Metrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileBackground()
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.space3) {
            Text(name).foregroundStyle(Palette.textSecondary).frame(width: 64, alignment: .leading)
            Text(value)
        }
        .font(Typo.caption)
        .accessibilityElement(children: .combine)
    }

    /// "Thu, Dec 24 · 45 minutes": the rest opens on tap.
    private func subtitle(_ log: WorkoutLog) -> String {
        var parts = [log.completedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())]
        if log.status != .completed { parts.append(log.status.label) }
        if let m = log.durationMinutes { parts.append(counted(m, "minute")) }
        return parts.joined(separator: " · ")
    }
}
