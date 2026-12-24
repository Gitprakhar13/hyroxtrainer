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
        let onPace = plan.stationsOnPace.filter { $0 }.count
        let behind = zip(Stations.names, plan.stationsOnPace).filter { !$0.1 }.map(\.0)
        return Screen(title: "Today", eyebrow: "\(plan.today.day), week \(plan.currentWeek) of \(plan.totalWeeks)") {
            HStack(spacing: Metrics.space2) {
                Pill("Sample")
                ProfileAvatarButton()
            }
        } content: {
            RaceRingCard(
                lit: plan.stationsOnPace,
                predicted: plan.predictedSeconds,
                goal: plan.goalSeconds,
                headline: "\(onPace) of 8 stations on pace",
                detail: RaceStrip.detail(goal: plan.goalSeconds, onPace: onPace, behind: behind),
                daysToGo: plan.daysToRace()
            )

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

// MARK: - Race strip

/// A slim strip under the title: a mini station ring, then the race in one
/// line (days to race, or the predicted finish) with a short detail under it.
/// Kept small so the day's plan card sits high on screen.
struct RaceRingCard: View {
    let lit: [Bool]
    let predicted: Int?
    let goal: Int?
    let headline: String
    let detail: String
    let daysToGo: Int?

    var body: some View {
        Card(padding: Metrics.space3) {
            HStack(spacing: Metrics.space3) {
                StationRing(lit: lit, lineWidth: 5)
                    .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 1) {
                    title
                        .font(Typo.numberDetail).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(detail).font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                if let daysToGo, predicted != nil {
                    Pill("\(max(0, daysToGo))d to go", foreground: Palette.accentText, background: Palette.blueTint)
                        .popIn(delay: 0.5)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: Text {
        if let predicted {
            return Text(RaceTime.format(predicted)) + Text(" predicted").foregroundStyle(Palette.textSecondary)
        }
        if let daysToGo {
            let days = max(0, daysToGo)
            return Text("\(days)") + Text(days == 1 ? " day to race" : " days to race").foregroundStyle(Palette.textSecondary)
        }
        return Text(headline)
    }
}

/// Short one-line details for the race strip.
enum RaceStrip {
    /// With a prediction: goal and how many stations are on pace.
    static func detail(goal: Int?, onPace: Int, behind: [String]) -> String {
        let pace = behind.isEmpty ? "all 8 stations on pace" : "\(onPace) of 8 stations on pace"
        guard let goal else { return pace.prefix(1).uppercased() + pace.dropFirst() }
        return "Goal \(RaceTime.format(goal)) · \(pace)"
    }

    /// Countdown only: race day and the plan week.
    static func detail(raceDay: Date?, week: Int?, of total: Int) -> String {
        let day = raceDay.map { "Race day \($0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))" }
        let progress = week.map { "week \($0) of \(total)" }
        let line = [day, progress].compactMap { $0 }.joined(separator: " · ")
        return line.prefix(1).uppercased() + line.dropFirst()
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
                .font(Typo.captionStrong)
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
