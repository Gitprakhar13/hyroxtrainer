import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

struct TodayView: View {
    @Environment(AppModel.self) private var app
    @State private var workout: WorkoutPlan?

    var body: some View {
        if let own = app.plans.activePlan {
            LiveTodayView(plan: own)
        } else {
            sampleToday
        }
    }

    private var sampleToday: some View {
        let plan = app.sample
        return Screen(title: "Today", eyebrow: TodayHeader.line(
            weekday: plan.today.day, week: plan.currentWeek, of: plan.totalWeeks, daysToRace: plan.daysToRace())) {
            HStack(spacing: Metrics.space2) {
                Pill("Sample")
                ProfileAvatarButton()
            }
        } content: {
            WeekPlanner(days: plan.thisWeek.enumerated().map { i, s in
                let isToday = i == plan.todayIndex
                let due = plan.thisWeek.filter { $0.kind != .rest }
                let context = Motivation.Context(
                    kind: s.kind, isKey: s.kind == .run && s.minutes >= 60, isToday: isToday, isPast: i < plan.todayIndex,
                    isDone: s.done, doneThisWeek: due.filter(\.done).count, dueThisWeek: due.count,
                    weekNumber: plan.currentWeek, totalWeeks: plan.totalWeeks, seed: i)
                let session = s.kind == .rest ? [] : [DaySession(
                    id: s.id, title: s.title, kind: s.kind, minutes: s.minutes, chips: [s.detail],
                    rationale: isToday ? s.why : nil, status: s.done ? "Done" : nil,
                    canStart: isToday && !s.done, canLog: false)]
                return DayPlan(id: s.id, letter: String(s.day.prefix(1)), name: s.day, heading: s.day,
                               sessions: session, isToday: isToday, isPast: i < plan.todayIndex,
                               motivation: Motivation.line(context))
            }, onStart: { _ in workout = WorkoutPlan(sample: plan.today) })
            .riseIn(delay: 0.42)

            MakeItMineButton(compact: false)
                .frame(maxWidth: .infinity)
        }
        .workoutCover(item: $workout) { workout in
            WorkoutView(plan: workout) { self.workout = nil }
        }
    }
}

/// The line above "Today": where you are and how far the race is.
enum TodayHeader {
    /// "Thursday · week 3 of 12 · 87 days to race".
    static func line(weekday: String, week: Int?, of total: Int, daysToRace: Int?) -> String {
        [weekday, week.map { "week \($0) of \(total)" }, daysToRace.map(countdown)].compactMap { $0 }.joined(separator: " · ")
    }

    static func countdown(_ days: Int) -> String {
        switch days {
        case ...0: "race day"
        case 1: "1 day to race"
        default: "\(days) days to race"
        }
    }
}

// MARK: - Chips

/// Wrapping chips, for a session with no exercise list.
struct FlowChips: View {
    let chips: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.space2) { chipViews }
            VStack(alignment: .leading, spacing: Metrics.space2) { chipViews }
        }
    }

    private var chipViews: some View {
        ForEach(chips, id: \.self) { chip in
            Text(chip)
                .font(Typo.caption)
                .lineLimit(1)
                .padding(.horizontal, Metrics.space3)
                .frame(minHeight: 28)
                .background(Palette.fill, in: Capsule())
        }
    }
}

extension View {
    /// Full screen on iOS; a sheet where full screen isn't offered.
    @ViewBuilder
    func workoutCover<Item: Identifiable, Cover: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Cover) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, content: content)
        #else
        sheet(item: item, content: content)
        #endif
    }
}
