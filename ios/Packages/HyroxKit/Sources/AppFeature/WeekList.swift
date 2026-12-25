import DesignSystem
import HyroxCore
import SwiftUI

/// Which week is on screen, how it's going, arrows, and one bar per week of
/// the plan. Part of the page, like the days under it.
struct WeekHeader: View {
    let phases: [JourneyPhase]
    let totalWeeks: Int
    let currentWeek: Int
    let viewingWeek: Int
    /// "2 of 5 done", "Lighter week", "Starts Jan 4".
    let detail: String
    var isComplete = false
    /// Nil on the sample plan, which has one week to show.
    var onSelect: ((Int) -> Void)? = nil

    var body: some View {
        VStack(spacing: Metrics.space2) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Week \(viewingWeek) of \(totalWeeks)").font(Typo.title)
                        .contentTransition(.numericText())
                    HStack(spacing: Metrics.space1) {
                        Text(subtitle).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        if isComplete {
                            Image(systemName: "trophy.fill").font(Typo.caption).foregroundStyle(Palette.success)
                                .accessibilityLabel("Week complete")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if let onSelect {
                    arrow("chevron.left", "Previous week", enabled: viewingWeek > 1) { onSelect(viewingWeek - 1) }
                    arrow("chevron.right", "Next week", enabled: viewingWeek < totalWeeks) { onSelect(viewingWeek + 1) }
                }
            }
            WeekBars(phases: phases, totalWeeks: totalWeeks, currentWeek: currentWeek, shown: viewingWeek, onSelect: onSelect)
        }
    }

    private var subtitle: String {
        let phase = phases.first { ($0.firstWeek...max($0.firstWeek, $0.lastWeek)).contains(viewingWeek) }
        return [phase.map { "\($0.name) phase" }, detail].compactMap { $0 }.joined(separator: " · ")
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(Typo.headline)
                .foregroundStyle(enabled ? Palette.accentText : Palette.separator)
                .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// The whole week as one line down the page, a stop per day, rest days
/// included. Each stretch of the line has the colour of that day's work, and
/// turns green once it's done. A tap opens the day in place: every exercise,
/// why it's there, and what you can do.
struct WeekList: View {
    let days: [DayPlan]
    var onStart: (String) -> Void
    var onLog: ((String) -> Void)? = nil
    var onAction: ((String, SessionSheet.Mode) -> Void)? = nil
    var onPutBack: ((String) -> Void)? = nil
    @State private var open: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One stop on the line: a session, or a rest day.
    private struct Stop: Identifiable {
        let day: DayPlan
        let session: DaySession?
        var id: String { session?.id ?? day.id }
    }

    var body: some View {
        let stops = days.flatMap { day -> [Stop] in
            day.sessions.isEmpty ? [Stop(day: day, session: nil)] : day.sessions.map { Stop(day: day, session: $0) }
        }
        VStack(spacing: 0) {
            ForEach(stops) { stop in
                let isFirst = stop.id == stops.first?.id, isLast = stop.id == stops.last?.id
                if let session = stop.session {
                    sessionRow(session, on: stop.day, isFirst: isFirst, isLast: isLast)
                } else {
                    restRow(stop.day, isFirst: isFirst, isLast: isLast)
                }
            }
        }
    }

    private func sessionRow(_ session: DaySession, on day: DayPlan, isFirst: Bool, isLast: Bool) -> some View {
        let isOpen = open == session.id
        let color = session.isDone ? Palette.success : session.isSkipped ? Palette.fill : session.kind.color
        return VStack(alignment: .leading, spacing: Metrics.space1) {
            Button {
                withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { open = isOpen ? nil : session.id }
            } label: {
                HStack(spacing: Metrics.space3) {
                    dayLabel(day)
                    KindBadge(session.kind, done: session.isDone)
                        .overlay(todayRing(day))
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Metrics.space1) {
                            Text(session.title).font(Typo.headline).strikethrough(session.isSkipped)
                                .foregroundStyle(session.isSkipped ? Palette.textSecondary : Palette.textPrimary)
                                .multilineTextAlignment(.leading)
                            if session.isKey {
                                Image(systemName: "star.fill").font(Typo.caption).foregroundStyle(Palette.strength)
                                    .accessibilityLabel("Key session")
                            }
                        }
                        Text(session.summary).font(Typo.subhead).foregroundStyle(Palette.textSecondary).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, Metrics.space2)
                .background(alignment: .leading) { line(color, above: !isFirst, below: !isLast && !isOpen) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("planDay")
            .accessibilityHint(isOpen ? "Hides the exercises" : "Shows the exercises")
            if isOpen {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    SessionDetails(session: session, onLog: onLog, onPutBack: onPutBack)
                    if session.canStart || session.canEdit {
                        HStack(spacing: Metrics.space2) {
                            if session.canStart { StartWorkoutButton { onStart(session.id) } }
                            if session.canEdit, let onAction {
                                SessionMenu(canInvite: session.canInvite) { onAction(session.id, $0) }
                            }
                        }
                    }
                }
                .padding(.bottom, Metrics.space4)
                .transition(.opacity)
            }
        }
    }

    private func restRow(_ day: DayPlan, isFirst: Bool, isLast: Bool) -> some View {
        HStack(spacing: Metrics.space3) {
            dayLabel(day)
            GlyphView(.rest, size: 20).foregroundStyle(Palette.rest)
                .frame(width: Metrics.iconTile, height: Metrics.iconTile)
                .overlay(todayRing(day))
            Text("Rest").font(Typo.headline).foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 0)
        }
        .frame(minHeight: Metrics.hitTarget)
        .background(alignment: .leading) { line(Palette.fill, above: !isFirst, below: !isLast) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planDay")
    }

    /// The stretch of the week's line behind one day, with a gap around its icon.
    private func line(_ color: Color, above: Bool, below: Bool) -> some View {
        VStack(spacing: Metrics.iconTile + Metrics.space1) {
            Rectangle().fill(above ? color : .clear)
            Rectangle().fill(below ? color : .clear)
        }
        .frame(width: 3)
        .frame(width: Metrics.iconTile)
        .padding(.leading, Metrics.hitTarget + Metrics.space3)
        .accessibilityHidden(true)
    }

    private func todayRing(_ day: DayPlan) -> some View {
        RoundedRectangle(cornerRadius: Metrics.tileRadius + 2, style: .continuous)
            .stroke(day.isToday ? Palette.accent : .clear, lineWidth: 2)
            .padding(-3)
    }

    private func dayLabel(_ day: DayPlan) -> some View {
        Text(day.isToday ? "Today" : day.name).font(day.isToday ? Typo.subheadStrong : Typo.subhead)
            .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: Metrics.hitTarget, alignment: .leading)
    }
}

/// A session's exercises, why it's in the plan, and what you can do with it.
struct SessionDetails: View {
    let session: DaySession
    var onLog: ((String) -> Void)? = nil
    var onPutBack: ((String) -> Void)? = nil

    var body: some View {
        if !session.steps.isEmpty {
            WorkoutTimeline(steps: session.steps, minutes: session.minutes, kind: session.kind)
        } else if !session.chips.isEmpty {
            FlowChips(chips: session.chips.map { PlainWords.clean($0) })
        }
        if let why = session.rationale {
            WhyLine(text: PlainWords.clean(why))
        }
        if session.canLog, let onLog {
            textButton("Already Done? Log It") { onLog(session.id) }
        }
        if session.isSkipped, let onPutBack {
            textButton("Put It Back") { onPutBack(session.id) }
        }
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity, minHeight: Metrics.hitTarget).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(Typo.subheadStrong)
        .foregroundStyle(Palette.accentText)
        // The tap area is taller than the words; don't let it add a gap.
        .padding(.vertical, -Metrics.space2)
    }
}
