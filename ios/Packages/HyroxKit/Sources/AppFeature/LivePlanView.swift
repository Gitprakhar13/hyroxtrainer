import DesignSystem
import HyroxCore
import SwiftUI

/// The person's own plan: the journey, any week's sessions, and moving or
/// skipping a session. Other plans are one tap away (switch any time, PLN-3).
struct LivePlanView: View {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    @State private var weekNumber: Int?
    @State private var moving: PlannedSession?
    @State private var showPlans = false
    @State private var open: PlannedSession?
    @State private var workout: WorkoutPlan?
    @State private var banner: Banner?

    /// The undo banner after a move or skip.
    struct Banner: Equatable {
        var text: String
        var session: PlannedSession
        var undoTo: LocalDay?
    }

    var body: some View {
        let todayWeek = plan.week(for: .today)?.number ?? 1
        let number = weekNumber ?? todayWeek
        let week = plan.weeks.first { $0.number == number }
        Screen(title: "Plan", eyebrow: plan.name) {
            Button { showPlans = true } label: {
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 36, height: 36)
                    .foregroundStyle(Palette.accentText)
                    .background(Palette.blueTint, in: Circle())
            }
            .accessibilityLabel("My plans")
        } content: {
            JourneyCard(phases: plan.phases.map { JourneyPhase($0) }, totalWeeks: plan.weeks.count, currentWeek: todayWeek,
                        viewingWeek: number, onSelect: { w in withAnimation(Motion.slide) { weekNumber = w } })
                .riseIn()

            HStack {
                Button { withAnimation(Motion.slide) { weekNumber = max(1, number - 1) } } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(number <= 1)
                .accessibilityLabel("Previous week")
                Spacer()
                VStack(spacing: 2) {
                    Text("Week \(number) · \(plan.phase(ofWeek: number)?.name ?? "")").font(Typo.title3)
                    if let week {
                        Text(weekDetail(week, number: number, todayWeek: todayWeek))
                            .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    }
                }
                .foregroundStyle(Palette.textPrimary)
                Spacer()
                Button { withAnimation(Motion.slide) { weekNumber = min(plan.weeks.count, number + 1) } } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(number >= plan.weeks.count)
                .accessibilityLabel("Next week")
            }
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Palette.accentText)

            if let week {
                VStack(spacing: Metrics.rowSpacing) {
                    ForEach(Array(week.sessions.enumerated()), id: \.element.id) { i, session in
                        let done = app.plans.isLogged(session.id)
                        Button { open = session } label: {
                            PlannedSessionRow(session: session, isDone: done, isToday: session.scheduledOn == .today)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { menu(for: session, in: week, done: done) }
                        .accessibilityHint("Opens the session")
                        .riseIn(i)
                    }
                }
                .id(number)
                if week.sessions.isEmpty {
                    Text("Rest week").font(Typo.body).foregroundStyle(Palette.textSecondary)
                }
                Text("Tap a session to see its moves, start it, move it or skip it.")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity)
            }
            if let message = app.plans.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
            }
        }
        .refreshable {
            await app.plans.refresh()
            await app.plans.refreshHistory()
        }
        .confirmationDialog("Move \(moving?.title ?? "session") to", isPresented: Binding(
            get: { moving != nil }, set: { if !$0 { moving = nil } }
        ), titleVisibility: .visible) {
            if let session = moving, let week {
                ForEach(freeDays(in: week, for: session), id: \.self) { day in
                    Button(day.date().formatted(.dateTime.weekday(.wide).day().month())) {
                        Task { await app.plans.move(session, to: day) }
                    }
                }
            }
        }
        .sheet(isPresented: $showPlans) { PlansListSheet() }
        .sheet(item: $open) { session in
            if let week = plan.weeks.first(where: { $0.sessions.contains { $0.id == session.id } }) {
                SessionSheet(
                    model: SessionSheetModel(session: session, week: week, plan: plan, isDone: app.plans.isLogged(session.id)),
                    onStart: {
                        open = nil
                        workout = WorkoutPlan(session: session)
                    },
                    onMove: { day in
                        let from = session.scheduledOn
                        open = nil
                        Task {
                            guard await app.plans.move(session, to: day) else { return }
                            show(Banner(text: "Moved to \(day.date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))",
                                        session: session, undoTo: from))
                        }
                    },
                    onSkip: { reason in
                        open = nil
                        Task {
                            guard await app.plans.skip(session, reason: reason.rawValue) else { return }
                            show(Banner(text: "Skipped \(session.title)", session: session, undoTo: nil))
                        }
                    },
                    onClose: { open = nil })
            }
        }
        .workoutCover(item: $workout) { running in
            WorkoutView(plan: running) { workout = nil }
        }
        .overlay(alignment: .top) {
            if let banner {
                UndoBanner(text: banner.text) { undo(banner) }
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.pop, value: banner)
    }

    private func show(_ b: Banner) {
        banner = b
        Task {
            try? await Task.sleep(for: .seconds(5))
            if banner == b { banner = nil }
        }
    }

    private func undo(_ b: Banner) {
        banner = nil
        // Act on the session as it is now (after the move or skip).
        let current = plan.weeks.flatMap(\.sessions).first { $0.id == b.session.id } ?? b.session
        Task {
            if let day = b.undoTo { await app.plans.move(current, to: day) } else { await app.plans.skip(current) }
        }
    }

    private func weekDetail(_ week: PlanWeek, number: Int, todayWeek: Int) -> String {
        if week.isDeload { return "Lighter week" }
        if number == todayWeek {
            let due = week.sessions.filter { $0.status == .planned }
            let done = due.filter { app.plans.isLogged($0.id) }.count
            return "\(done) of \(due.count) done"
        }
        return "Starts \(week.startDate.date().formatted(date: .abbreviated, time: .omitted))"
    }

    @ViewBuilder
    private func menu(for session: PlannedSession, in week: PlanWeek, done: Bool) -> some View {
        if !done {
            Button { moving = session } label: { Label("Move to another day", systemImage: "calendar") }
                .disabled(freeDays(in: week, for: session).isEmpty)
            Button { Task { await app.plans.skip(session) } } label: {
                session.status == .skipped
                    ? Label("Put back in the plan", systemImage: "arrow.uturn.backward")
                    : Label("Skip", systemImage: "forward.fill")
            }
        }
    }

    /// Days this week with nothing else planned, before race day and not in
    /// the past (the server checks the same rules).
    private func freeDays(in week: PlanWeek, for session: PlannedSession) -> [LocalDay] {
        let taken = Set(week.sessions.filter { $0.id != session.id && $0.status == .planned }.map(\.scheduledOn))
        let race = plan.goal?.raceDate
        return (0..<7).map { week.startDate.adding(days: $0) }.filter { day in
            day != session.scheduledOn && !taken.contains(day) && day >= .today && (race.map { day < $0 } ?? true)
        }
    }
}

/// All the person's plans. Switching pauses the current one; it can come back.
struct PlansListSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(app.plans.plans) { plan in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plan.name).font(Typo.headline)
                            Text(detail(plan)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer()
                        if plan.status == .active {
                            Pill("Active", foreground: Palette.greenText, background: Palette.greenTint)
                        } else {
                            Button(plan.status == .draft ? "Start" : "Switch") {
                                Task {
                                    await app.plans.switchTo(plan)
                                    dismiss()
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(Palette.accent)
                        }
                    }
                }
                Section {
                    Button {
                        dismiss()
                        app.startOwnPlan()
                    } label: { Label("Build a New Plan", systemImage: "plus.circle.fill") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("My Plans")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func detail(_ plan: PlanSummary) -> String {
        var parts = [plan.status.rawValue.capitalized]
        if let race = plan.raceDate { parts.append("race \(race.date().formatted(date: .abbreviated, time: .omitted))") }
        if let goal = plan.targetSeconds { parts.append("goal \(RaceTime.format(goal))") }
        return parts.joined(separator: " · ")
    }
}
