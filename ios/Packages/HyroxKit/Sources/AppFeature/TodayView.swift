import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

struct TodayView: View {
    @Environment(AppModel.self) private var app
    @State private var workout: WorkoutPlan?
    @State private var toStart: String?
    @State private var selection: String?

    var body: some View {
        if let own = app.plans.activePlan {
            LiveTodayView(plan: own)
        } else {
            sampleToday
        }
    }

    private var sampleToday: some View {
        let plan = app.sample
        return Screen(title: "Today", compact: true, eyebrow: TodayHeader.line(
            weekday: plan.today.day, week: plan.currentWeek, of: plan.totalWeeks, daysToRace: plan.daysToRace())) {
            HStack(spacing: Metrics.space2) {
                HeroChip("Sample")
                ProfileAvatarButton()
            }
        } top: {
            TodayTop(days: WeekDays.sample(plan), selection: $selection).riseIn()
        } content: {
            WeekPlanner(days: WeekDays.sample(plan), selection: selection, onStart: { workout = plan.workout($0) }, toStart: $toStart)
                .riseIn()

            MakeItMineButton(compact: false)
                .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let toStart { PinnedStart { workout = plan.workout(toStart) } }
        }
        .workoutCover(item: $workout) { workout in
            WorkoutView(plan: workout) { self.workout = nil }
        }
    }
}

extension SamplePlan {
    /// The workout of the chosen day of the sample week.
    func workout(_ id: String) -> WorkoutPlan? {
        thisWeek.first { $0.id == id }.map { WorkoutPlan(sample: $0) }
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
        fullScreenCover(item: item) { content($0).screenColor(.blue) }
        #else
        sheet(item: item, content: content)
        #endif
    }
}
