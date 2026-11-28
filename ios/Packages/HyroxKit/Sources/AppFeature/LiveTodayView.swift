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

            let sessions = today?.sessions ?? []
            if sessions.isEmpty {
                Card(background: Palette.tealTint) {
                    HStack(spacing: 12) {
                        IconTile(TrainingKind.rest.symbol, color: Palette.tealText, tint: Palette.card)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Rest day").font(Typo.headline)
                            if let next = today?.nextSession {
                                Text("Next: \(next.title), \(next.scheduledOn.weekdayShort())").font(Typo.caption)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                }
                .riseIn(delay: 0.42)
            }
            ForEach(Array(sessions.enumerated()), id: \.element.id) { i, session in
                let log = today?.log(for: session)
                VStack(spacing: 2) {
                    SessionHeroCard(
                        title: session.title,
                        kind: session.kind,
                        minutes: session.targetMinutes,
                        chips: session.blocks.prefix(4).map(\.label),
                        rationale: session.rationale,
                        status: status(log: log, session: session)
                    ) {
                        workout = WorkoutPlan(session: session)
                    }
                    if log == nil && session.status != .skipped && !app.plans.isLogged(session.id) {
                        Button("Already Done? Log It") { logging = LogTarget(session: session) }
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(Palette.accentText)
                            .frame(minHeight: 44)
                    }
                }
                .riseIn(i, delay: 0.42)
            }

            if let week {
                WeekTiles(days: (0..<7).map { offset in
                    let d = week.startDate.adding(days: offset)
                    let s = week.sessions.first { $0.scheduledOn == d && $0.status != .removed }
                    return DayTile(id: d.iso, label: String(d.weekdayShort().prefix(1)), name: d.weekdayShort(),
                                   title: s?.title ?? "Rest", kind: s?.kind ?? .rest,
                                   done: s.map { app.plans.isLogged($0.id) } ?? false,
                                   isToday: d == day)
                })
                .riseIn(delay: 0.48)
            }
            if let message = app.plans.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
            }
        }
        .refreshable {
            await app.plans.refresh()
            await app.plans.refreshHistory()
        }
        .sheet(item: $logging) { LogSessionSheet(session: $0.session, minutes: $0.minutes) }
        .workoutCover(item: $workout) { running in
            WorkoutView(plan: running) { workout = nil }
        }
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
