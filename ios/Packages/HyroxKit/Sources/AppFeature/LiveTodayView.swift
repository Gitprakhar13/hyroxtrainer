import DesignSystem
import HyroxCore
import SwiftUI

/// Today for the person's own active plan.
struct LiveTodayView: View {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    @State private var logging: LogTarget?
    @State private var workout: WorkoutPlan?
    @State private var open: PlannedSession?

    /// A session to log, with minutes from a finished workout if there was one.
    struct LogTarget: Identifiable {
        var session: PlannedSession
        var minutes: Int?
        var id: UUID { session.id }
    }

    var body: some View {
        let today = app.plans.today
        let day = today?.date ?? .today
        let week = plan.week(for: day)
        let lit = Self.stationsOnPace(plan.prediction)
        Screen(title: "Today", eyebrow: eyebrow(day: day, week: week)) {
            ProfileAvatarButton()
        } content: {
            RaceRingCard(
                lit: lit,
                predicted: plan.prediction?.totalSeconds,
                goal: plan.goal?.targetSeconds,
                headline: plan.prediction == nil ? plan.name : "\(lit.filter { $0 }.count) of 8 stations on pace",
                detail: ringDetail(lit),
                daysToGo: today?.plan?.daysToRace
            )

            if let first = Self.upcomingStart(plan, today: day) {
                // The plan hasn't begun: show the real day, not week 1's Monday.
                PrePlanCard(today: day, start: first, session: Self.firstSession(plan), onOpen: { open = $0 })
                    .riseIn(delay: 0.42)
                CoachCard().riseIn(delay: 0.5)
            } else if let week {
                WeekPlanner(days: dayPlans(week: week, today: day), onStart: { id in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        workout = WorkoutPlan(session: session)
                    }
                }, onLog: { id in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        logging = LogTarget(session: session)
                    }
                }, onOpen: { id in
                    open = week.sessions.first { $0.id.uuidString == id }
                })
                .riseIn(delay: 0.42)
                CoachCard().riseIn(delay: 0.5)
            } else if let next = today?.nextSession {
                Card(background: Palette.tealTint) {
                    Text("Your plan starts \(next.scheduledOn.date().formatted(date: .abbreviated, time: .omitted)) with \(next.title).")
                        .font(Typo.headline)
                }
            }
            if let message = app.plans.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
            }
        }
        .refreshable {
            await app.plans.refresh()
            await app.plans.refreshHistory()
            await app.coach.refresh()
        }
        .sheet(item: $logging) { LogSessionSheet(session: $0.session, minutes: $0.minutes) }
        .sheet(item: $open) { session in
            if let week = plan.weeks.first(where: { $0.sessions.contains { $0.id == session.id } }) {
                SessionSheet(
                    model: SessionSheetModel(session: session, week: week, plan: plan, isDone: app.plans.isLogged(session.id)),
                    onStart: {
                        open = nil
                        workout = WorkoutPlan(session: session)
                    },
                    onMove: { day in
                        open = nil
                        Task { await app.plans.move(session, to: day) }
                    },
                    onSkip: { reason in
                        open = nil
                        Task { await app.plans.skip(session, reason: reason.rawValue) }
                    },
                    onClose: { open = nil })
            }
        }
        .workoutCover(item: $workout) { running in
            WorkoutView(plan: running) { workout = nil }
        }
    }

    /// The week's seven days for the strip and the drop card.
    private func dayPlans(week: PlanWeek, today: LocalDay) -> [DayPlan] {
        let live = week.sessions.filter { $0.status != .removed }
        let due = live.filter { $0.status == .planned }
        let doneCount = due.filter { app.plans.isLogged($0.id) }.count
        return (0..<7).map { offset in
            let d = week.startDate.adding(days: offset)
            let sessions = live.filter { $0.scheduledOn == d }
            let isToday = d == today
            let isPast = d < today
            let items = sessions.map { session -> DaySession in
                let state = isToday ? status(log: app.plans.today?.log(for: session), session: session) : status(of: session)
                return DaySession(
                    id: session.id.uuidString, title: session.title, kind: session.kind, minutes: session.targetMinutes,
                    chips: session.blocks.prefix(4).map(\.label), rationale: session.rationale, status: state,
                    canStart: isToday && state == nil, canLog: (isToday || isPast) && state == nil)
            }
            let first = sessions.first
            let context = Motivation.Context(
                kind: first?.kind ?? .rest, isKey: first?.isKey ?? false, isToday: isToday, isPast: isPast,
                isDone: !items.isEmpty && items.allSatisfy { $0.status != nil && $0.status != "Skipped" },
                doneThisWeek: doneCount, dueThisWeek: due.count, weekNumber: week.number, totalWeeks: plan.weeks.count,
                isLighterWeek: week.isDeload, daysToRace: app.plans.today?.plan?.daysToRace, seed: week.number + offset)
            let date = d.date()
            return DayPlan(id: d.iso, letter: String(d.weekdayShort().prefix(1)), name: d.weekdayShort(),
                           heading: date.formatted(.dateTime.weekday(.wide).day().month()),
                           sessions: items, isToday: isToday, isPast: isPast, motivation: Motivation.line(context))
        }
    }

    /// Done, waiting to sync or skipped, for a day other than today.
    private func status(of session: PlannedSession) -> String? {
        if app.plans.pendingLogs.contains(where: { $0.request.sessionId == session.id }) { return "Done · syncs when you're online" }
        if app.plans.isLogged(session.id) { return "Done" }
        return session.status == .skipped ? "Skipped" : nil
    }

    private func eyebrow(day: LocalDay, week: PlanWeek?) -> String {
        let weekday = day.date().formatted(.dateTime.weekday(.wide))
        if let start = Self.upcomingStart(plan, today: day) {
            let days = day.days(until: start)
            return "\(weekday) · plan starts \(days == 1 ? "tomorrow" : "in \(days) days")"
        }
        guard let week else { return weekday }
        return "\(weekday), week \(week.number) of \(plan.weeks.count)"
    }

    private func ringDetail(_ lit: [Bool]) -> String {
        guard plan.prediction != nil else { return "Add a 5 km time in Profile to see your predicted finish." }
        let behind = zip(Stations.names, lit).filter { !$0.1 }.map(\.0)
        return behind.isEmpty ? "Every station is on goal pace." : "\(ListFormatter.localizedString(byJoining: behind)) need work."
    }

    private func status(log: WorkoutLog?, session: PlannedSession) -> String? {
        if let log {
            return "\(log.status.label)\(log.durationMinutes.map { " · \($0) min" } ?? "")\(log.rpe.map { " · RPE \($0)" } ?? "")"
        }
        if app.plans.pendingLogs.contains(where: { $0.request.sessionId == session.id }) {
            return "Done · syncs when you're online"
        }
        return session.status == .skipped ? "Skipped" : nil
    }

    /// The plan's first day when it is still ahead of today, else nil.
    static func upcomingStart(_ plan: PlanTree, today: LocalDay) -> LocalDay? {
        guard let start = plan.weeks.map(\.startDate).min(), today < start else { return nil }
        return start
    }

    /// The first session still planned, for the preview before the plan starts.
    static func firstSession(_ plan: PlanTree) -> PlannedSession? {
        plan.weeks.flatMap(\.sessions).filter { $0.status == .planned }.min { $0.scheduledOn < $1.scheduledOn }
    }

    /// A station is on pace when its predicted time is at or under target.
    static func stationsOnPace(_ prediction: Prediction?) -> [Bool] {
        guard let gaps = prediction?.stationGapSeconds else { return Array(repeating: false, count: 8) }
        return (0..<8).map { $0 < gaps.count && gaps[$0] <= 0 }
    }
}

/// Today before the plan's first week: the real date, when the plan starts
/// and a preview of the first session with Read More.
struct PrePlanCard: View {
    let today: LocalDay
    let start: LocalDay
    let session: PlannedSession?
    var onOpen: (PlannedSession) -> Void

    var body: some View {
        let days = today.days(until: start)
        VStack(alignment: .leading, spacing: 12) {
            Text("Today · \(today.date().formatted(.dateTime.weekday(.wide).day().month()))")
                .font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary)

            HStack(spacing: 12) {
                IconTile(TrainingKind.rest.symbol, color: TrainingKind.rest.color, tint: TrainingKind.rest.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your plan starts \(start.date().formatted(.dateTime.weekday(.wide).day().month()))")
                        .font(Typo.headline)
                    Text(days == 1 ? "Rest today. Your first session is tomorrow."
                         : "Rest up, or take an easy walk. Your first session is in \(days) days.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let session {
                Divider().overlay(Palette.separator)
                Text("First session · \(session.scheduledOn.date().formatted(.dateTime.weekday(.wide)))")
                    .font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                HStack(spacing: 12) {
                    IconTile(session.kind.symbol, color: session.kind.color, tint: session.kind.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.title).font(.system(.title3, weight: .heavy))
                        Text(PlannedSessionRow.meta(session)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                ForEach(PlannedSessionRow.lines(session), id: \.self) { line in
                    Text("\(Text(line.name).foregroundStyle(Palette.textPrimary))\(Text(line.detail.isEmpty ? "" : "  \(line.detail)").foregroundStyle(Palette.textSecondary))")
                        .font(.subheadline)
                }
                Button { onOpen(session) } label: { Label("Read More", systemImage: "text.alignleft") }
                    .buttonStyle(.secondary)
                    .accessibilityHint("Shows why it's in your plan and how to do each move")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}
