import Combine
import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

/// The person's own plan: any week on one screen, each day opening in place.
/// Other plans are one tap away (switch any time, PLN-3).
struct LivePlanView: View {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    @State private var weekNumber: Int?
    @State private var showPlans = false
    @State private var open: OpenSession?
    @State private var logging: LogTarget?
    @State private var workout: WorkoutPlan?
    /// Today, kept in state so the list moves on at midnight or when the
    /// app comes back to the foreground on a new day.
    @State private var today: LocalDay = .today
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let todayWeek = plan.week(for: today)?.number ?? 1
        let number = weekNumber ?? todayWeek
        let week = plan.weeks.first { $0.number == number }
        Screen(title: "Plan", eyebrow: [plan.name, app.plans.today?.plan?.daysToRace.map(TodayHeader.countdown)].compactMap { $0 }.joined(separator: " · ")) {
            Button { showPlans = true } label: {
                Image(systemName: "rectangle.stack.fill")
                    .font(Typo.subheadStrong)
                    .frame(width: 36, height: 36)
                    .foregroundStyle(Palette.accentText)
                    .background(Palette.blueTint, in: Circle())
            }
            .accessibilityLabel("My plans")
        } content: {
            VStack(spacing: Metrics.space3) {
                WeekCard(phases: plan.phases.map { JourneyPhase($0) }, totalWeeks: plan.weeks.count, currentWeek: todayWeek,
                         viewingWeek: number, detail: week.map { weekDetail($0, isCurrent: number == todayWeek) } ?? "",
                         isComplete: week.map { isComplete($0) } ?? false,
                         onSelect: { w in withAnimation(Motion.smooth) { weekNumber = w } })
                if let week {
                    WeekList(days: WeekDays.live(plan, week: week, today: today, app: app, includesWarmups: true),
                             onStart: { id in with(id) { workout = WorkoutPlan(session: $0) } },
                             onLog: { id in with(id) { logging = LogTarget(session: $0) } },
                             onAction: { id, mode in with(id) { open = OpenSession(session: $0, mode: mode) } },
                             onPutBack: { id in with(id) { session in Task { await app.plans.skip(session) } } })
                        .id(number)
                        .transition(.opacity)
                }
            }
            .riseIn()
            if let message = app.plans.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { rollDay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            rollDay()
        }
        .refreshable {
            rollDay()
            await app.plans.refresh()
            await app.plans.refreshHistory()
        }
        .sheet(isPresented: $showPlans) { PlansListSheet() }
        .sessionHost(plan: plan, open: $open, workout: $workout, logging: $logging)
    }

    private func with(_ id: String, _ action: (PlannedSession) -> Void) {
        if let found = plan.weeks.flatMap(\.sessions).first(where: { $0.id.uuidString == id }) { action(found) }
    }

    /// On a new day, show the week that holds it (unless the person is looking at another week).
    private func rollDay() {
        let now = LocalDay.today
        guard now != today else { return }
        let oldWeek = plan.week(for: today)?.number
        today = now
        if weekNumber == oldWeek { weekNumber = nil }
    }

    private func training(in week: PlanWeek) -> [PlannedSession] {
        week.sessions.filter { $0.status == .planned && $0.kind != .rest && $0.scheduledOn >= week.startDate }
    }

    private func isComplete(_ week: PlanWeek) -> Bool {
        let due = training(in: week)
        return !due.isEmpty && due.allSatisfy { app.plans.isLogged($0.id) }
    }

    private func weekDetail(_ week: PlanWeek, isCurrent: Bool) -> String {
        if isCurrent {
            let due = training(in: week)
            return "\(due.filter { app.plans.isLogged($0.id) }.count) of \(due.count) done"
        }
        return week.isDeload ? "lighter week" : "starts \(week.startDate.date().formatted(.dateTime.month(.abbreviated).day()))"
    }
}

/// All the person's plans. Switching pauses the current one; it can come back.
/// A plan that is not active can be deleted: swipe left (or long-press) and
/// confirm. The active plan has no Delete; switch to another plan first.
struct PlansListSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: PlanSummary?
    @State private var deleteError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(app.plans.plans) { plan in
                        row(plan)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if plan.status != .active {
                                    Button(role: .destructive) { pendingDelete = plan } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                            .contextMenu {
                                if plan.status != .active {
                                    Button(plan.status == .draft ? "Start This Plan" : "Switch to This Plan",
                                           systemImage: "arrow.left.arrow.right") { switchTo(plan) }
                                    Button("Delete Plan", systemImage: "trash", role: .destructive) { pendingDelete = plan }
                                }
                            }
                    }
                } footer: {
                    if app.plans.plans.contains(where: { $0.status != .active }) {
                        Text("Swipe left on a plan you no longer need to delete it. To delete your active plan, switch to another one first.")
                    }
                }
                Section {
                    Button {
                        dismiss()
                        app.startOwnPlan()
                    } label: { Label("Build a New Plan", systemImage: "plus.circle.fill") }
                }
            }
            .animation(Motion.smooth, value: app.plans.plans.map(\.id))
            .scrollContentBackground(.hidden)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("My Plans")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog(
                pendingDelete.map { "Delete \($0.name)?" } ?? "Delete plan?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { plan in
                Button("Delete Plan", role: .destructive) {
                    Task {
                        if !(await app.plans.delete(plan)) {
                            deleteError = app.plans.errorMessage ?? "The plan couldn't be deleted. Try again."
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its weeks and sessions are removed. Workouts you logged stay in your history.")
            }
            .alert("Couldn't Delete Plan", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteError ?? "")
            }
            .sensoryFeedback(.success, trigger: app.plans.plans.count) { old, new in new < old }
        }
    }

    private func row(_ plan: PlanSummary) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.name).font(Typo.headline)
                Text(Self.detail(plan)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Spacer()
            if plan.status == .active {
                Pill.onTrack("Active")
            } else {
                Button(plan.status == .draft ? "Start" : "Switch") { switchTo(plan) }
                    .buttonStyle(.bordered)
                    .tint(Palette.accent)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(plan.status == .active ? "" : "Swipe left to delete")
    }

    private func switchTo(_ plan: PlanSummary) {
        Task {
            await app.plans.switchTo(plan)
            dismiss()
        }
    }

    /// The line under a plan's name. Dates tell apart plans with the same
    /// name: "Paused · Nov 30, 2026 – Feb 21, 2027 · 12 weeks", or the race
    /// day and goal time for a race plan.
    static func detail(_ plan: PlanSummary, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var parts = [plan.status.rawValue.capitalized]
        if let race = plan.raceDate {
            parts.append("race \(race.date(calendar: calendar).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)))")
        } else {
            let range = plan.startDate.date(calendar: calendar)..<plan.endDate.date(calendar: calendar)
            let style = Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            parts.append(range.formatted(style))
            let weeks = (plan.startDate.days(until: plan.endDate, calendar: calendar) + 1 + 6) / 7
            if weeks > 0 { parts.append(weeks == 1 ? "1 week" : "\(weeks) weeks") }
        }
        if let goal = plan.targetSeconds { parts.append("goal \(RaceTime.format(goal))") }
        return parts.joined(separator: " · ")
    }
}
