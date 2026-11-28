import DesignSystem
import HyroxCore
import SwiftUI

/// Today for the person's own active plan.
struct LiveTodayView: View {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    @State private var logging: PlannedSession?

    var body: some View {
        let today = app.plans.today
        let day = today?.date ?? .today
        let week = plan.week(for: day)
        Screen(title: "Today", showsSampleBanner: false) {
            PlanHeroCard(plan: plan, daysToRace: today?.plan?.daysToRace)
                .overlay(alignment: .trailing) {
                    if let week {
                        ZStack {
                            ProgressRing(progress: Double(week.number) / Double(max(plan.weeks.count, 1)), color: Palette.orange, lineWidth: 8)
                            VStack(spacing: 0) {
                                Text("Wk \(week.number)").font(.system(size: 15, weight: .heavy))
                                Text("of \(plan.weeks.count)").font(Typo.micro).foregroundStyle(Palette.textOnDarkSecondary)
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .padding(.trailing, 18)
                    }
                }

            let sessions = today?.sessions ?? []
            if sessions.isEmpty {
                Card(background: Palette.tealTint) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Rest day", systemImage: TrainingKind.rest.symbol).font(Typo.headline)
                        if let next = today?.nextSession {
                            Text("Next: \(next.title), \(next.scheduledOn.weekdayShort())").font(Typo.body)
                        }
                    }
                    .foregroundStyle(Palette.ink)
                }
            }
            ForEach(sessions) { session in
                TodaySessionCard(session: session, log: today?.log(for: session)) { logging = session }
            }

            if let week {
                WeekStrip(week: week, today: day, logs: app.plans.weekLogs + (today?.logs ?? []))
            }
            if let message = app.plans.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.orangeDeep)
            }
        }
        .refreshable { await app.plans.refresh() }
        .sheet(item: $logging) { LogSessionSheet(session: $0) }
    }
}

struct TodaySessionCard: View {
    let session: PlannedSession
    let log: WorkoutLog?
    var onLog: () -> Void

    var body: some View {
        Card(background: session.kind.tint) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    KindBadge(session.kind, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("TODAY · \(session.kind.label.uppercased())").font(Typo.micro).foregroundStyle(session.kind.color)
                        Text(session.title).font(.system(size: 20, weight: .heavy))
                    }
                    Spacer()
                    Text("\(session.targetMinutes) min").font(.system(size: 14, weight: .bold))
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(session.blocks) { block in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(session.kind.color).frame(width: 6, height: 6)
                            Text(block.label).font(.system(size: 15, weight: .semibold))
                            Text(block.detail).font(Typo.body).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
                if let rationale = session.rationale {
                    Label(rationale, systemImage: "lightbulb.fill").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                if let log {
                    Label("\(log.status.label)\(log.durationMinutes.map { " · \($0) min" } ?? "")\(log.rpe.map { " · RPE \($0)" } ?? "")",
                          systemImage: "checkmark.circle.fill")
                        .font(Typo.headline).foregroundStyle(Palette.teal)
                } else if session.status == .skipped {
                    Label("Skipped", systemImage: "forward.fill").font(Typo.headline).foregroundStyle(Palette.textSecondary)
                } else {
                    Button("Log it", action: onLog).buttonStyle(.primary)
                }
            }
            .foregroundStyle(Palette.ink)
        }
    }
}

/// Seven days of the current week, with done marks.
struct WeekStrip: View {
    let week: PlanWeek
    let today: LocalDay
    let logs: [WorkoutLog]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("This week").font(Typo.headline)
                    Spacer()
                    if week.isDeload { Text("Lighter week").font(Typo.caption).foregroundStyle(Palette.teal) }
                }
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { offset in
                        let day = week.startDate.adding(days: offset)
                        let session = week.sessions.first { $0.scheduledOn == day && $0.status != .removed }
                        let kind = session?.kind ?? .rest
                        let done = session.map { s in logs.contains { $0.sessionId == s.id } } ?? false
                        VStack(spacing: 6) {
                            Text(day.weekdayShort()).font(Typo.micro).foregroundStyle(Palette.textSecondary)
                            ZStack {
                                Circle().fill(done ? kind.color : kind.tint)
                                Image(systemName: done ? "checkmark" : kind.symbol)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(done ? .white : kind.color)
                            }
                            .frame(width: 36, height: 36)
                            .overlay(Circle().stroke(day == today ? Palette.ink : .clear, lineWidth: 2))
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(day.weekdayShort()), \(session?.title ?? "Rest")\(done ? ", done" : "")")
                    }
                }
            }
        }
    }
}
