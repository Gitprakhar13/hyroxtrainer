import DesignSystem
import HyroxCore
import SwiftUI

/// Which week is on screen: arrows, the phase, how it's going, and one bar
/// per week of the plan.
struct WeekCard: View {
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
        Card(padding: Metrics.space3) {
            VStack(spacing: Metrics.space2) {
                HStack {
                    if let onSelect {
                        arrow("chevron.left", "Previous week", enabled: viewingWeek > 1) { onSelect(viewingWeek - 1) }
                    }
                    VStack(spacing: 0) {
                        Text("Week \(viewingWeek) of \(totalWeeks)").font(Typo.headline)
                            .contentTransition(.numericText())
                        HStack(spacing: Metrics.space1) {
                            Text(subtitle).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                            if isComplete {
                                Image(systemName: "trophy.fill").font(Typo.caption).foregroundStyle(Palette.success)
                                    .accessibilityLabel("Week complete")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    if let onSelect {
                        arrow("chevron.right", "Next week", enabled: viewingWeek < totalWeeks) { onSelect(viewingWeek + 1) }
                    }
                }
                WeekBars(phases: phases, totalWeeks: totalWeeks, currentWeek: currentWeek, shown: viewingWeek, onSelect: onSelect)
            }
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

/// The whole week, one short row per day, rest days included. A tap opens
/// the day in place: every exercise, why it's there, and what you can do.
struct WeekList: View {
    let days: [DayPlan]
    var onStart: (String) -> Void
    var onLog: ((String) -> Void)? = nil
    var onAction: ((String, SessionSheet.Mode) -> Void)? = nil
    var onPutBack: ((String) -> Void)? = nil
    @State private var open: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Metrics.rowSpacing) {
            ForEach(days) { day in
                if day.sessions.isEmpty {
                    restRow(day)
                } else {
                    ForEach(day.sessions) { sessionRow($0, on: day) }
                }
            }
        }
    }

    private func sessionRow(_ session: DaySession, on day: DayPlan) -> some View {
        let isOpen = open == session.id
        return VStack(alignment: .leading, spacing: Metrics.space3) {
            Button {
                withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { open = isOpen ? nil : session.id }
            } label: {
                HStack(spacing: Metrics.space3) {
                    dayLabel(day)
                    icon(session)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Metrics.space1) {
                            Text(session.title).font(Typo.headline).strikethrough(session.isSkipped)
                                .foregroundStyle(session.isSkipped ? Palette.textSecondary : Palette.textPrimary)
                                .multilineTextAlignment(.leading)
                            if session.isKey {
                                Image(systemName: "star.fill").font(Typo.caption).foregroundStyle(Palette.accent)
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("planDay")
            .accessibilityHint(isOpen ? "Hides the exercises" : "Shows the exercises")
            if isOpen {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    if session.canStart { StartWorkoutButton { onStart(session.id) } }
                    SessionDetails(session: session, onLog: onLog, onAction: onAction, onPutBack: onPutBack)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Metrics.space3)
        .padding(.vertical, Metrics.space2)
        .rowCard()
        .overlay(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
            .strokeBorder(day.isToday ? Palette.accent : .clear, lineWidth: 2))
    }

    private func restRow(_ day: DayPlan) -> some View {
        HStack(spacing: Metrics.space3) {
            dayLabel(day)
            Image(systemName: TrainingKind.rest.symbol).font(Typo.subhead).foregroundStyle(TrainingKind.rest.color)
                .frame(width: Metrics.iconTile)
            Text("Rest").font(Typo.headline).foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metrics.space3)
        .frame(minHeight: Metrics.hitTarget)
        .rowCard()
        .overlay(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
            .strokeBorder(day.isToday ? Palette.accent : .clear, lineWidth: 2))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planDay")
    }

    private func dayLabel(_ day: DayPlan) -> some View {
        Text(day.isToday ? "Today" : day.name).font(Typo.subhead)
            .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: Metrics.hitTarget, alignment: .leading)
    }

    private func icon(_ session: DaySession) -> some View {
        let done = session.isDone
        return IconTile(done ? "checkmark" : session.kind.symbol,
                        color: done ? Palette.onAccent : session.kind.color,
                        tint: done ? Palette.success : session.kind.tint)
    }
}

/// A session's exercises, why it's in the plan, and what you can do with it.
struct SessionDetails: View {
    let session: DaySession
    var onLog: ((String) -> Void)? = nil
    var onAction: ((String, SessionSheet.Mode) -> Void)? = nil
    var onPutBack: ((String) -> Void)? = nil

    var body: some View {
        if !session.steps.isEmpty {
            SessionSteps(steps: session.steps)
        } else if !session.chips.isEmpty {
            FlowChips(chips: session.chips.map { PlainWords.clean($0) })
        }
        if let why = session.rationale {
            Label(PlainWords.clean(why), systemImage: "lightbulb.fill")
                .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if session.canLog, let onLog {
            textButton("Already Done? Log It") { onLog(session.id) }
        }
        if session.canEdit, let onAction {
            SessionActions(canInvite: session.canInvite) { onAction(session.id, $0) }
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
    }
}
