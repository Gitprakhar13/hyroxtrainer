import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

/// Today for the person's own active plan.
struct LiveTodayView: View {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    @State private var logging: LogTarget?
    @State private var workout: WorkoutPlan?
    @State private var open: OpenSession?
    /// The hero's Start Workout has scrolled away, so one stays at the bottom.
    @State private var startScrolledAway = false

    var body: some View {
        let today = app.plans.today
        let day = today?.date ?? .today
        let week = plan.week(for: day)
        Screen(title: "Today", eyebrow: eyebrow(day: day, week: week, daysToRace: today?.plan?.daysToRace)) {
            ProfileAvatarButton()
        } content: {
            TodayNotices(invites: app.social.forToday(day))

            if let first = Self.upcomingStart(plan, today: day) {
                // The plan hasn't begun: show the real day, not week 1's Monday.
                PrePlanCard(today: day, start: first,
                            warmups: plan.weeks.flatMap(\.sessions).filter { $0.scheduledOn == day && $0.status != .removed },
                            session: Self.firstSession(plan, from: first),
                            isDone: { app.plans.isLogged($0.id) },
                            onStart: { workout = WorkoutPlan(session: $0) },
                            onLog: { logging = LogTarget(session: $0) },
                            canInvite: { app.social.canInvite(to: $0) },
                            onAction: { open = OpenSession(session: $0, mode: $1) })
                    .riseIn()
            } else if let week {
                WeekPlanner(days: WeekDays.live(plan, week: week, today: day, app: app), onStart: { id in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        workout = WorkoutPlan(session: session)
                    }
                }, onLog: { id in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        logging = LogTarget(session: session)
                    }
                }, onAction: { id, mode in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        open = OpenSession(session: session, mode: mode)
                    }
                }, onPutBack: { id in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        Task { await app.plans.skip(session) }
                    }
                }, onStartScrolledAway: { startScrolledAway = $0 })
                .riseIn()
                if app.reminders.shouldOffer { ReminderOfferCard().riseIn(delay: 0.1) }
            } else if let next = today?.nextSession {
                Card(background: Palette.tealTint) {
                    Text("Your plan starts \(next.scheduledOn.date().formatted(date: .abbreviated, time: .omitted)) with \(next.title).")
                        .font(Typo.headline)
                }
            }
            if let message = app.plans.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
            }
        }
        .refreshable {
            await app.plans.refresh()
            await app.plans.refreshHistory()
            await app.coach.refresh()
        }
        .safeAreaInset(edge: .bottom) {
            if startScrolledAway, let session = todayToStart {
                StartWorkoutButton { workout = WorkoutPlan(session: session) }
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.vertical, Metrics.space2)
                    .background(.bar)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.snappy, value: startScrolledAway)
        .sessionHost(plan: plan, open: $open, workout: $workout, logging: $logging)
    }

    /// Today's first session still to do, the one on the hero card.
    private var todayToStart: PlannedSession? {
        let day = app.plans.today?.date ?? .today
        return plan.week(for: day)?.sessions.first {
            $0.scheduledOn == day && $0.status == .planned && $0.kind != .rest && WeekDays.status(of: $0, app: app) == nil
        }
    }

    private func eyebrow(day: LocalDay, week: PlanWeek?, daysToRace: Int?) -> String {
        let weekday = day.date().formatted(.dateTime.weekday(.wide))
        if let start = Self.upcomingStart(plan, today: day) {
            let days = day.days(until: start)
            return "\(weekday) · week 1 starts \(days == 1 ? "tomorrow" : "in \(days) days")"
        }
        return TodayHeader.line(weekday: weekday, week: week?.number, of: plan.weeks.count, daysToRace: daysToRace)
    }

    /// The plan's first day when it is still ahead of today, else nil.
    static func upcomingStart(_ plan: PlanTree, today: LocalDay) -> LocalDay? {
        guard let start = plan.weeks.map(\.startDate).min(), today < start else { return nil }
        return start
    }

    /// Week 1's first session, for the preview before the plan starts.
    /// Warm-up days (dated before week 1's Monday) are not it.
    static func firstSession(_ plan: PlanTree, from start: LocalDay) -> PlannedSession? {
        plan.weeks.flatMap(\.sessions).filter { $0.status == .planned && $0.scheduledOn >= start }
            .min { $0.scheduledOn < $1.scheduledOn }
    }
}

/// Today before the plan's first week: the real date, today's warm-up
/// (every step in full, with Start) when there is one, when week 1 starts, and a
/// preview of its first session.
struct PrePlanCard: View {
    let today: LocalDay
    let start: LocalDay
    var warmups: [PlannedSession] = []
    let session: PlannedSession?
    var isDone: (PlannedSession) -> Bool = { _ in false }
    var onStart: (PlannedSession) -> Void = { _ in }
    var onLog: (PlannedSession) -> Void = { _ in }
    var canInvite: (PlannedSession) -> Bool = { _ in false }
    var onAction: (PlannedSession, SessionSheet.Mode) -> Void

    var body: some View {
        let days = today.days(until: start)
        let startText = start.date().formatted(.dateTime.weekday(.wide).day().month())
        VStack(alignment: .leading, spacing: Metrics.space3) {
            Text("Today · \(today.date().formatted(.dateTime.weekday(.wide).day().month()))")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary)

            Label {
                Text(warmups.isEmpty
                     ? "Week 1 starts \(startText). \(days == 1 ? "Rest today; your first session is tomorrow." : "Rest up, or take an easy walk.")"
                     : "Warm-up day. Week 1 starts \(startText); until then, short easy sessions get you moving.")
                    .font(Typo.subhead)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "calendar").foregroundStyle(Palette.accent)
            }
            .padding(Metrics.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))

            if warmups.isEmpty {
                HStack(spacing: Metrics.space3) {
                    IconTile(TrainingKind.rest.symbol, color: TrainingKind.rest.color, tint: TrainingKind.rest.tint)
                    Text("Rest day").font(Typo.headline)
                }
            }
            ForEach(warmups) { warmup in
                SessionHeader(title: warmup.title, kind: warmup.kind, minutes: warmup.targetMinutes,
                              exercises: warmup.blocks.count)
                if isDone(warmup) {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .font(Typo.headline).foregroundStyle(Palette.greenText)
                } else {
                    StartWorkoutButton { onStart(warmup) }
                }
                SessionSteps(steps: DayStep.steps(for: warmup))
                if !isDone(warmup) {
                    Button { onLog(warmup) } label: {
                        Text("Already Done? Log It").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .font(Typo.subheadStrong)
                    .foregroundStyle(Palette.accentText)
                }
            }

            if let session {
                Divider().overlay(Palette.separator)
                Text("Week 1 starts with · \(session.scheduledOn.date().formatted(.dateTime.weekday(.wide)))")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                SessionHeader(title: session.title, kind: session.kind, minutes: session.targetMinutes,
                              exercises: session.blocks.count)
                SessionSteps(steps: DayStep.steps(for: session))
                SessionActions(canInvite: canInvite(session)) { onAction(session, $0) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Metrics.space4)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}
