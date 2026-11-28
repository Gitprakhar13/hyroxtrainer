import DesignSystem
import HyroxCore
import SwiftUI

/// Today for the person's own active plan.
struct LiveTodayView: View {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    @State private var logging: LogTarget?
    @State private var workout: WorkoutPlan?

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

            if let week {
                WeekPlanner(days: dayPlans(week: week, today: day), onStart: { id in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        workout = WorkoutPlan(session: session)
                    }
                }, onLog: { id in
                    if let session = week.sessions.first(where: { $0.id.uuidString == id }) {
                        logging = LogTarget(session: session)
                    }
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

    /// A station is on pace when its predicted time is at or under target.
    static func stationsOnPace(_ prediction: Prediction?) -> [Bool] {
        guard let gaps = prediction?.stationGapSeconds else { return Array(repeating: false, count: 8) }
        return (0..<8).map { $0 < gaps.count && gaps[$0] <= 0 }
    }
}
