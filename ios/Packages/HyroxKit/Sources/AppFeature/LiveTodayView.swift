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
    /// The chosen day's workout still to do: what the pinned button starts.
    @State private var toStart: String?
    /// The day tapped in the week strip; today until then.
    @State private var selection: String?

    var body: some View {
        let today = app.plans.today
        let day = today?.date ?? .today
        let week = plan.week(for: day)
        let start = Self.upcomingStart(plan, today: day)
        let days = week.map { WeekDays.live(plan, week: $0, today: day, app: app) } ?? []
        Screen(title: "Today", compact: true, eyebrow: eyebrow(day: day, week: week, daysToRace: today?.plan?.daysToRace)) {
            ProfileAvatarButton()
        } top: {
            if let start {
                let left = day.days(until: start)
                Text(left == 1 ? "Week 1 starts tomorrow" : "Week 1 starts in \(left) days").font(Typo.largeTitle)
                    .accessibilityAddTraits(.isHeader)
            } else if let week {
                TodayTop(days: days, selection: $selection, onAction: { id, mode in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        open = OpenSession(session: session, mode: mode)
                    }
                })
                .riseIn()
            }
        } content: {
            if days.chosen(selection)?.isToday ?? true {
                RecoveryNotice(restDay: days.first(where: \.isToday)?.kind == .rest)
            }
            TodayNotices(invites: app.social.forToday(day))

            if let first = start {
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
                WeekPlanner(days: days, selection: selection, onStart: { id in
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
                }, toStart: $toStart)
                .riseIn()
                if app.reminders.shouldOffer { ReminderOfferCard().riseIn(delay: 0.1) }
            } else if let next = today?.nextSession {
                Card {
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
            await app.coach.refresh(force: true)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let session = plan.weeks.flatMap(\.sessions).first(where: { $0.id.uuidString == toStart }) {
                PinnedStart { workout = WorkoutPlan(session: session) }
            }
        }
        .animation(Motion.snappy, value: toStart)
        .sessionHost(plan: plan, open: $open, workout: $workout, logging: $logging)
    }

    private func eyebrow(day: LocalDay, week: PlanWeek?, daysToRace: Int?) -> String {
        let weekday = day.date().formatted(.dateTime.weekday(.wide))
        if let start = Self.upcomingStart(plan, today: day) {
            let days = day.days(until: start)
            return "\(weekday) · \(days == 1 ? "first session tomorrow" : "getting ready")"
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
/// preview of its first session, which can be started early.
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
                Image(systemName: "calendar").foregroundStyle(Palette.textPrimary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if warmups.isEmpty {
                HStack(spacing: Metrics.space3) {
                    KindBadge(.rest)
                    Text("Rest day").font(Typo.headline)
                }
            }
            ForEach(warmups) { warmup in
                SessionHeader(title: warmup.title, kind: warmup.kind, minutes: warmup.targetMinutes,
                              exercises: warmup.blocks.count)
                if isDone(warmup) {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .font(Typo.headline).foregroundStyle(Palette.textPrimary)
                }
                StartWorkoutButton(isDone: isDone(warmup)) { onStart(warmup) }
                WorkoutTimeline(steps: DayStep.steps(for: warmup), minutes: warmup.targetMinutes, kind: warmup.kind)
                if !isDone(warmup) {
                    Button { onLog(warmup) } label: {
                        Text("Already Done? Log It").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .font(Typo.subheadStrong)
                    .foregroundStyle(Palette.textPrimary)
                }
            }

            if let session {
                Divider().overlay(Palette.separator)
                Text("Week 1 starts with · \(session.scheduledOn.date().formatted(.dateTime.weekday(.wide)))")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                SessionHeader(title: session.title, kind: session.kind, minutes: session.targetMinutes,
                              exercises: session.blocks.count,
                              menu: isDone(session) ? nil : SessionMenu(canInvite: canInvite(session)) { onAction(session, $0) })
                StartWorkoutButton(isDone: isDone(session)) { onStart(session) }
                WorkoutTimeline(steps: DayStep.steps(for: session), minutes: session.targetMinutes, kind: session.kind)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
