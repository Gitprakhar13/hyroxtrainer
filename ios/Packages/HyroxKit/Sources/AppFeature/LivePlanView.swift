import Combine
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
    /// Today, kept in state so the list moves on at midnight or when the
    /// app comes back to the foreground on a new day.
    @State private var today: LocalDay = .today
    @State private var showEarlier = false
    @Environment(\.scenePhase) private var scenePhase

    /// The undo banner after a move or skip.
    struct Banner: Equatable {
        var text: String
        var session: PlannedSession
        var undoTo: LocalDay?
    }

    var body: some View {
        let todayWeek = plan.week(for: today)?.number ?? 1
        let number = weekNumber ?? todayWeek
        let week = plan.weeks.first { $0.number == number }
        Screen(title: "Plan", eyebrow: plan.name) {
            Button { showPlans = true } label: {
                Image(systemName: "rectangle.stack.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .foregroundStyle(Palette.accentText)
                    .background(Palette.blueTint, in: Circle())
            }
            .accessibilityLabel("My plans")
        } content: {
            JourneyCard(phases: plan.phases.map { JourneyPhase($0) }, totalWeeks: plan.weeks.count, currentWeek: todayWeek,
                        viewingWeek: number, onSelect: { w in withAnimation(Motion.smooth) { weekNumber = w } })
                .riseIn()

            Card {
                VStack(spacing: Metrics.space3) {
                    HStack {
                        Button { withAnimation(Motion.smooth) { weekNumber = max(1, number - 1) } } label: {
                            Image(systemName: "chevron.left").frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                        }
                        .disabled(number <= 1)
                        .accessibilityLabel("Previous week")
                        Spacer()
                        VStack(spacing: 2) {
                            Text("Week \(number) of \(plan.weeks.count)").font(Typo.headline)
                            Text(plan.phase(ofWeek: number)?.name ?? "").font(Typo.caption)
                                .foregroundStyle(Palette.textSecondary)
                        }
                        .foregroundStyle(Palette.textPrimary)
                        Spacer()
                        Button { withAnimation(Motion.smooth) { weekNumber = min(plan.weeks.count, number + 1) } } label: {
                            Image(systemName: "chevron.right").frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                        }
                        .disabled(number >= plan.weeks.count)
                        .accessibilityLabel("Next week")
                    }
                    .font(Typo.headline)
                    .foregroundStyle(Palette.accentText)
                    if let week {
                        weekProgress(week, number: number, todayWeek: todayWeek)
                    }
                }
            }

            if let week {
                let split = Self.split(week.sessions, today: today, isCurrentWeek: number == todayWeek)
                VStack(spacing: Metrics.rowSpacing) {
                    if !split.earlier.isEmpty {
                        EarlierRow(count: split.earlier.count,
                                   done: split.earlier.filter { app.plans.isLogged($0.id) }.count,
                                   expanded: showEarlier) {
                            withAnimation(Motion.smooth) { showEarlier.toggle() }
                        }
                        if showEarlier {
                            ForEach(split.earlier) { session in
                                row(session, in: week, isToday: false)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                    }
                    ForEach(Array(split.upcoming.enumerated()), id: \.element.id) { i, session in
                        row(session, in: week, isToday: session.scheduledOn == today)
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
                    onClose: { open = nil },
                    trainTogether: app.social.canInvite(to: session) ? session : nil)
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
        .animation(Motion.smooth, value: banner)
    }

    private func row(_ session: PlannedSession, in week: PlanWeek, isToday: Bool) -> some View {
        let done = app.plans.isLogged(session.id)
        return Button { open = session } label: {
            PlannedSessionRow(session: session, week: week, isDone: done, isToday: isToday)
        }
        .buttonStyle(.plain)
        .contextMenu { menu(for: session, in: week, done: done) }
        .accessibilityHint("Opens the session")
    }

    /// On a new day, follow it: fold the days now gone and show the week
    /// that holds today (unless the person is looking at another week).
    private func rollDay() {
        let now = LocalDay.today
        guard now != today else { return }
        let oldWeek = plan.week(for: today)?.number
        today = now
        showEarlier = false
        if weekNumber == oldWeek { weekNumber = nil }
    }

    /// Splits a week's sessions so the list leads with today. On the week
    /// that holds today, days already gone go to `earlier` (folded above
    /// today's card); other weeks keep every day in `upcoming`. If nothing
    /// is left this week (the plan has ended), nothing is folded.
    static func split(_ sessions: [PlannedSession], today: LocalDay, isCurrentWeek: Bool)
        -> (earlier: [PlannedSession], upcoming: [PlannedSession]) {
        guard isCurrentWeek else { return ([], sessions) }
        let earlier = sessions.filter { $0.scheduledOn < today }
        let upcoming = sessions.filter { $0.scheduledOn >= today }
        return upcoming.isEmpty ? ([], sessions) : (earlier, upcoming)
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

    /// This week: "3 of 5 done" with a bar. Other weeks: lighter week or
    /// when it starts.
    @ViewBuilder
    private func weekProgress(_ week: PlanWeek, number: Int, todayWeek: Int) -> some View {
        if number == todayWeek && !week.isDeload {
            let due = week.sessions.filter { $0.status == .planned && $0.kind != .rest }
            let done = due.filter { app.plans.isLogged($0.id) }.count
            WeekProgressBar(done: done, due: due.count)
        } else {
            Text(weekDetail(week, number: number, todayWeek: todayWeek))
                .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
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
        // Warm-up days before week 1's Monday stay where they are.
        if session.scheduledOn < week.startDate { return [] }
        let taken = Set(week.sessions.filter { $0.id != session.id && $0.status == .planned }.map(\.scheduledOn))
        let race = plan.goal?.raceDate
        return (0..<7).map { week.startDate.adding(days: $0) }.filter { day in
            day != session.scheduledOn && !taken.contains(day) && day >= .today && (race.map { day < $0 } ?? true)
        }
    }
}

/// The folded row for this week's days already gone: "Earlier this week".
/// Tapping it opens those sessions in place above today's card.
private struct EarlierRow: View {
    let count: Int
    let done: Int
    let expanded: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.accentText)
                    .frame(width: 30, height: 30)
                    .background(Palette.blueTint, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Earlier this week").font(Typo.headline).foregroundStyle(Palette.textPrimary)
                    Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .rowCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Earlier this week, \(detail)")
        .accessibilityHint(expanded ? "Hides past sessions" : "Shows past sessions")
    }

    private var detail: String {
        let sessions = count == 1 ? "1 session" : "\(count) sessions"
        return done > 0 ? "\(sessions) · \(done) done" : sessions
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
                Pill("Active", foreground: Palette.greenText, background: Palette.greenTint)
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
