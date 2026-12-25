import DesignSystem
import HyroxCore
import SwiftUI

/// A plan week as days, built once for Today's strip and Plan's list, so a
/// session reads and behaves the same on both.
@MainActor
enum WeekDays {
    /// Monday to Sunday. `includesWarmups` adds the warm-up days dated
    /// before week 1's Monday in front.
    static func live(_ plan: PlanTree, week: PlanWeek, today: LocalDay, app: AppModel, includesWarmups: Bool = false) -> [DayPlan] {
        let live = week.sessions.filter { $0.status != .removed }
        // Only the week's seven days count, not warm-up days before Monday.
        let weekEnd = week.startDate.adding(days: 7)
        let due = live.filter { $0.status == .planned && $0.scheduledOn >= week.startDate && $0.scheduledOn < weekEnd }
        let doneCount = due.filter { app.plans.isLogged($0.id) }.count
        let warmups = includesWarmups ? Set(live.map(\.scheduledOn).filter { $0 < week.startDate }).sorted() : []
        return (warmups + (0..<7).map { week.startDate.adding(days: $0) }).map { d in
            let sessions = live.filter { $0.scheduledOn == d }
            let isToday = d == today
            let isPast = d < today
            let items = sessions.map { session -> DaySession in
                let state = status(of: session, app: app)
                let toDo = state == nil && session.status == .planned
                return DaySession(
                    id: session.id.uuidString, title: session.title, kind: session.kind, minutes: session.targetMinutes,
                    chips: session.blocks.prefix(4).map(\.label), rationale: session.rationale, status: state,
                    canStart: session.kind != .rest, canLog: session.kind != .rest && !app.plans.isLogged(session.id),
                    steps: DayStep.steps(for: session), isKey: session.isKey,
                    canEdit: toDo, canInvite: toDo && app.social.canInvite(to: session, today: today))
            }
            let first = sessions.first
            let context = Motivation.Context(
                kind: first?.kind ?? .rest, isKey: first?.isKey ?? false, isToday: isToday, isPast: isPast,
                isDone: !items.isEmpty && items.allSatisfy(\.isDone), isPartial: items.contains(where: \.isPartial),
                doneThisWeek: doneCount, dueThisWeek: due.count, weekNumber: week.number, totalWeeks: plan.weeks.count,
                isLighterWeek: week.isDeload, daysToRace: app.plans.today?.plan?.daysToRace,
                seed: week.number + week.startDate.days(until: d))
            return DayPlan(id: d.iso, letter: String(d.weekdayShort().prefix(1)), name: d.weekdayShort(),
                           heading: d.date().formatted(.dateTime.weekday(.wide).day().month()),
                           sessions: items, isToday: isToday, isPast: isPast, motivation: Motivation.line(context))
        }
    }

    /// What was logged, waiting to sync, done or skipped; nil while still to do.
    static func status(of session: PlannedSession, app: AppModel) -> String? {
        let pending = app.plans.pendingLogs.last { $0.request.sessionId == session.id }
        if let log = app.plans.log(of: session.id), pending == nil || log.status == .completed {
            // The details are for the day on Today; elsewhere "Done" is enough.
            guard app.plans.today?.log(for: session) != nil else { return log.status.label }
            return "\(log.status.label)\(log.durationMinutes.map { " · \(counted($0, "minute"))" } ?? "")\(log.rpe.map { " · \(Effort.short($0))" } ?? "")"
        }
        if let pending {
            return "\(pending.request.status.label) · syncs when you're online"
        }
        return session.status == .skipped ? "Skipped" : nil
    }

    /// The sample plan's week, with real exercises.
    static func sample(_ plan: SamplePlan) -> [DayPlan] {
        let due = plan.thisWeek.filter { $0.kind != .rest }
        return plan.thisWeek.enumerated().map { i, s in
            let isToday = i == plan.todayIndex
            let context = Motivation.Context(
                kind: s.kind, isKey: s.kind == .run && s.minutes >= 60, isToday: isToday, isPast: i < plan.todayIndex,
                isDone: s.done, doneThisWeek: due.filter(\.done).count, dueThisWeek: due.count,
                weekNumber: plan.currentWeek, totalWeeks: plan.totalWeeks, seed: i)
            let session = s.kind == .rest ? [] : [DaySession(
                id: s.id, title: s.title, kind: s.kind, minutes: s.minutes, chips: [s.detail],
                rationale: s.why, status: s.done ? "Done" : nil,
                canStart: true, canLog: false, steps: DayStep.steps(s.blocks, kind: s.kind))]
            return DayPlan(id: s.id, letter: String(s.day.prefix(1)), name: s.day, heading: s.day,
                           sessions: session, isToday: isToday, isPast: i < plan.todayIndex,
                           motivation: Motivation.line(context))
        }
    }
}
