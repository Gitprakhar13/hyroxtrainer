import DesignSystem
import HyroxCore
import SwiftUI

/// The generated draft, before the person accepts it (V4 "Plan ready"):
/// the ring fills, then the journey, week 1 and the race targets.
struct PlanPreviewView: View {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    var onAccept: () -> Void
    var onBack: () -> Void
    @State private var accepting = false
    /// The week showing in the carousel.
    @State private var viewing: Int? = 1

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    VStack(spacing: Metrics.space4) {
                        StationRing(lit: Array(repeating: true, count: 8), lineWidth: 12) {
                            VStack(spacing: 0) {
                                Text("\(plan.weeks.count)").font(Typo.numberLarge).monospacedDigit()
                                Text("weeks").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                            }
                        }
                        .frame(width: 168, height: 168)
                        VStack(spacing: Metrics.space1) {
                            Text("Your plan is ready").font(Typo.largeTitle)
                            Text(subtitle).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        }
                        .multilineTextAlignment(.center)
                        .riseIn(delay: 0.5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Metrics.space2)

                    JourneyCard(phases: plan.phases.map { JourneyPhase($0) }, totalWeeks: plan.weeks.count, currentWeek: nil,
                                viewingWeek: viewing, onSelect: { w in withAnimation(Motion.smooth) { viewing = w } })
                        .riseIn(delay: 0.55)
                    weekCarousel.riseIn(delay: 0.6)
                    if let targets = plan.targets {
                        TargetsCard(targets: targets, prediction: plan.prediction)
                    }
                    if let message = app.plans.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(Typo.caption).foregroundStyle(Palette.danger)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
            }
            VStack(spacing: Metrics.space1) {
                Button {
                    accepting = true
                    onAccept()
                } label: {
                    if accepting && app.plans.errorMessage == nil { ProgressView().tint(Palette.onAccent) } else { Text("Start This Plan") }
                }
                .buttonStyle(.primary)
                Button("Change My Answers", action: onBack)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.accentText)
                    .frame(minHeight: 44)
            }
            .padding(Metrics.gutter)
            .background(Palette.background)
        }
        .foregroundStyle(Palette.textPrimary)
    }

    /// Every week, one page each; swipe or tap the journey to move.
    private var weekCarousel: some View {
        let weeks = plan.weeks.sorted { $0.number < $1.number }
        return VStack(alignment: .leading, spacing: Metrics.space2) {
            HStack {
                Text("Week \(viewing ?? 1)").font(Typo.title)
                Text(plan.phase(ofWeek: viewing ?? 1)?.name ?? "").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                Spacer()
                Text("Swipe for more weeks").font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Metrics.space3) {
                    ForEach(weeks) { week in
                        VStack(spacing: Metrics.rowSpacing) {
                            if week.isDeload {
                                Label("Lighter week to absorb the training", systemImage: "arrow.down.right")
                                    .font(Typo.caption).foregroundStyle(Palette.tealText)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(week.sessions) { session in
                                PlannedSessionRow(session: session, week: week)
                            }
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(week.number)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $viewing)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let race = plan.goal?.raceDate { parts.append(race.date().formatted(.dateTime.weekday(.abbreviated).month().day())) }
        parts.append("starts \(plan.startDate.date().formatted(.dateTime.weekday(.abbreviated).month().day()))")
        if let predicted = plan.prediction?.totalSeconds { parts.append("predicted \(RaceTime.format(predicted))") }
        return parts.joined(separator: " · ")
    }
}

/// Gradient summary card: name, countdown or length, goal and prediction.
struct PlanHeroCard: View {
    let plan: PlanTree
    var daysToRace: Int? = nil

    var body: some View {
        HeroCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                Text(plan.name).font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
                if let daysToRace {
                    Text("\(max(0, daysToRace)) days to go").font(Typo.numberLarge).monospacedDigit()
                } else {
                    Text("\(plan.weeks.count) weeks").font(Typo.numberLarge).monospacedDigit()
                }
                Text(subtitle).font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let race = plan.goal?.raceDate {
            parts.append("Race \(race.date().formatted(date: .abbreviated, time: .omitted))")
        }
        if let goal = plan.goal?.targetSeconds { parts.append("Goal \(RaceTime.format(goal))") }
        else if plan.tier == "finisher" { parts.append("Goal: finish strong") }
        if let predicted = plan.prediction?.totalSeconds { parts.append("Predicted \(RaceTime.format(predicted))") }
        return parts.joined(separator: " · ")
    }
}

struct JourneyPhase: Identifiable {
    var id: String { "\(type)-\(firstWeek)" }
    var name: String
    var type: String
    var firstWeek: Int
    var lastWeek: Int

    init(name: String, type: String, firstWeek: Int, lastWeek: Int) {
        self.name = name
        self.type = type
        self.firstWeek = firstWeek
        self.lastWeek = lastWeek
    }

    init(_ phase: PlanPhase) {
        self.init(name: phase.name, type: phase.type, firstWeek: phase.firstWeek, lastWeek: phase.lastWeek)
    }
}

/// Base, build, peak, taper: one bar per week, colored by phase, with
/// the current week outlined.
struct JourneyCard: View {
    let phases: [JourneyPhase]
    let totalWeeks: Int
    /// This week: earlier weeks show solid, later ones faded.
    let currentWeek: Int?
    /// The week on screen, ringed. Defaults to this week.
    var viewingWeek: Int?
    /// Tapping a week jumps to it.
    var onSelect: ((Int) -> Void)?

    var body: some View {
        let shown = viewingWeek ?? currentWeek
        let current = shown.flatMap { w in phases.first { w >= $0.firstWeek && w <= $0.lastWeek } }
        Card {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                HStack {
                    Text(current.map { "\($0.name) phase" } ?? "\(totalWeeks)-week journey").font(Typo.headline)
                    Spacer()
                    if let shown {
                        Pill("Week \(shown) of \(totalWeeks)", foreground: Palette.accentText, background: Palette.blueTint)
                    }
                }
                WeekBars(phases: phases, totalWeeks: totalWeeks, currentWeek: currentWeek, shown: shown, onSelect: onSelect)
                // Each label starts under its phase's first week.
                GeometryReader { geo in
                    let unit = geo.size.width / Double(max(totalWeeks, 1))
                    ForEach(phases) { phase in
                        Text(phase.name)
                            .font(Typo.caption)
                            .foregroundStyle(Palette.phase(phase.type))
                            .brightness(-0.12)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(width: max(unit * Double(phase.lastWeek - phase.firstWeek + 1), 36), alignment: .leading)
                            .offset(x: min(unit * Double(phase.firstWeek - 1), geo.size.width - 36))
                    }
                }
                .frame(height: 16)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One bar per week, coloured by phase, solid up to this week, with the
/// week on screen ringed. Tapping a bar jumps to it.
struct WeekBars: View {
    let phases: [JourneyPhase]
    let totalWeeks: Int
    let currentWeek: Int?
    let shown: Int?
    var onSelect: ((Int) -> Void)?

    var body: some View {
        HStack(spacing: Metrics.space1) {
            ForEach(1...max(totalWeeks, 1), id: \.self) { week in
                let phase = phases.first { week >= $0.firstWeek && week <= $0.lastWeek }
                let past = currentWeek.map { week <= $0 } ?? true
                Capsule()
                    .fill(Palette.phase(phase?.type ?? "base"))
                    .opacity(past ? 1 : 0.28)
                    .frame(height: 10)
                    .overlay {
                        if week == shown {
                            Capsule().stroke(Palette.accent, lineWidth: 2).padding(-3)
                        }
                    }
                    .animation(Motion.snappy, value: shown)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect?(week) }
                    .popIn(delay: Double(week) * 0.025)
            }
        }
        .frame(height: onSelect == nil ? 16 : 28)
        .accessibilityHidden(true)
    }
}

/// Per-segment race budget from the goal-time model, with predicted gaps.
struct TargetsCard: View {
    let targets: SegmentTargets
    let prediction: Prediction?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                Text("Race targets").font(Typo.title)
                row("Running, 8 x 1 km", color: Palette.accent, seconds: targets.runSeconds.reduce(0, +),
                    gap: prediction.map { $0.runSeconds.reduce(0, +) - targets.runSeconds.reduce(0, +) })
                ForEach(Array(Stations.names.enumerated()), id: \.offset) { i, name in
                    if i < targets.stationSeconds.count {
                        row(name, color: Palette.stations[i], seconds: targets.stationSeconds[i], gap: prediction?.stationGapSeconds?[safe: i])
                    }
                }
                row("Roxzone", color: Palette.rest, seconds: targets.roxzoneSeconds, gap: nil)
                if prediction == nil {
                    Text("Add a 5 km time in Profile to see where you'd gain the most time.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
        }
    }

    private func row(_ name: String, color: Color, seconds: Int, gap: Int?) -> some View {
        HStack(spacing: Metrics.space3) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(name).font(Typo.subhead)
            Spacer()
            if let gap, gap > 0 {
                Label("+\(Pace.format(gap))", systemImage: "exclamationmark.circle")
                    .font(Typo.caption).foregroundStyle(Palette.danger)
                    .accessibilityLabel("\(gap) seconds to find")
            }
            Text(seconds >= 3600 ? RaceTime.format(seconds) : Pace.format(seconds))
                .font(Typo.subhead).monospacedDigit()
        }
    }
}

/// One planned session as a list row card.
struct PlannedSessionRow: View {
    let session: PlannedSession
    /// The session's week, for the "Day 1 of 4" badge.
    var week: PlanWeek? = nil
    var isDone = false
    var isToday = false

    var body: some View {
        SessionRowView(
            kind: session.kind,
            title: session.title,
            subtitle: Self.meta(session),
            lines: session.status == .skipped ? [] : Self.lines(session),
            badge: week.flatMap { Self.dayBadge(session, in: $0) },
            isDone: isDone,
            isToday: isToday,
            isKey: session.isKey,
            isSkipped: session.status == .skipped
        )
    }

    /// "Mon · 30 min · Easy effort (4 of 10)", or "Mon · Skipped".
    static func meta(_ session: PlannedSession) -> String {
        var parts = [session.scheduledOn.weekdayShort()]
        if session.status == .skipped { return (parts + ["Skipped"]).joined(separator: " · ") }
        if session.targetMinutes > 0 { parts.append("\(session.targetMinutes) minutes") }
        if let rpe = session.targetRpe { parts.append(Effort.label(rpe)) }
        return parts.joined(separator: " · ")
    }

    /// "Day 2 of 4": where the session falls among the week's training
    /// sessions. Warm-up days before week 1's Monday read "Warm-up"; rest
    /// days and skipped or removed sessions get no badge and aren't counted.
    static func dayBadge(_ session: PlannedSession, in week: PlanWeek) -> String? {
        if session.scheduledOn < week.startDate { return "Warm-up" }
        guard session.status == .planned, session.kind != .rest else { return nil }
        let counted = week.sessions
            .filter { $0.status == .planned && $0.kind != .rest && $0.scheduledOn >= week.startDate }
            .sorted { ($0.scheduledOn, $0.title) < ($1.scheduledOn, $1.title) }
        guard let i = counted.firstIndex(where: { $0.id == session.id }) else { return nil }
        return "Day \(i + 1) of \(counted.count)"
    }

    /// One line per exercise, up to four, then "+ 2 more".
    static func lines(_ session: PlannedSession, limit: Int = 4) -> [SessionRowLine] {
        var lines = session.blocks.prefix(limit).map { SessionRowLine(name: $0.label, detail: $0.detail) }
        let extra = session.blocks.count - limit
        if extra > 0 { lines.append(SessionRowLine(name: "+ \(extra) more", detail: "")) }
        return lines
    }
}

/// One exercise under a session row: "Jog" and "8 x 1 min · easy effort (4 of 10)".
struct SessionRowLine: Hashable {
    var name: String
    var detail: String
}

/// Row card shared by the sample and live plans. Exercise lines, when
/// given, each get their own line so nothing is cut off mid-phrase.
struct SessionRowView: View {
    let kind: TrainingKind
    let title: String
    let subtitle: String
    var lines: [SessionRowLine] = []
    /// Top-right badge, such as "Day 1 of 4".
    var badge: String? = nil
    var isDone = false
    var isToday = false
    var isKey = false
    var isSkipped = false

    var body: some View {
        HStack(alignment: lines.isEmpty ? .center : .top, spacing: Metrics.space3) {
            KindBadge(kind)
            VStack(alignment: .leading, spacing: Metrics.space1) {
                // The badge shares the title's line only, so the text below
                // has the whole width.
                HStack(alignment: .top, spacing: Metrics.space2) {
                    Text(title).font(Typo.headline)
                        .foregroundStyle(kind == .rest || isSkipped ? Palette.textSecondary : Palette.textPrimary)
                        .strikethrough(isSkipped)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: Metrics.space2) {
                        if badge != nil || (isKey && (isDone || isToday)) {
                            // Top-right corner: the star sits just left of the day badge.
                            HStack(spacing: Metrics.space2) {
                                if isKey { star }
                                if let badge {
                                    Pill(badge, foreground: isDone ? Palette.greenText : Palette.accentText,
                                         background: isDone ? Palette.greenTint : Palette.blueTint)
                                        .fixedSize()
                                        .accessibilitySortPriority(1)  // read before the title
                                }
                            }
                        }
                        if isDone {
                            Image(systemName: "checkmark.circle.fill")
                                .font(Typo.title)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Palette.green)
                                .popIn(delay: 0.3)
                                .accessibilityLabel("Done")
                        } else if isToday {
                            Pill("Today", foreground: Palette.onAccent, background: Palette.accent)
                        } else if isKey, badge == nil {
                            star
                        }
                    }
                }
                Text(subtitle).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: Metrics.space1) {
                        ForEach(lines, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: Metrics.space2) {
                                Circle().fill(kind.color.opacity(0.55)).frame(width: 5, height: 5)
                                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                                Text("\(Text(line.name).foregroundStyle(Palette.textPrimary))\(Text(line.detail.isEmpty ? "" : " · \(line.detail)").foregroundStyle(Palette.textSecondary))")
                                    .font(Typo.subhead)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, Metrics.space2)
                }
            }
        }
        .padding(.leading, Metrics.space3)
        .padding(.trailing, Metrics.space4)
        .padding(.vertical, lines.isEmpty ? Metrics.space3 : Metrics.space4)
        .frame(minHeight: 60)
        .rowCard()
        .overlay(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
            .strokeBorder(isToday ? Palette.accent : .clear, lineWidth: 2))
        .accessibilityElement(children: .combine)
    }

    private var star: some View {
        Image(systemName: "star.fill").font(Typo.caption).foregroundStyle(Palette.accent)
            .accessibilityLabel("Key session")
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
