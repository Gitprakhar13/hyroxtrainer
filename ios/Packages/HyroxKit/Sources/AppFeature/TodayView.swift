import DesignSystem
import HyroxCore
import SwiftUI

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
            HStack(spacing: 6) {
                Pill("Sample")
                ProfileAvatarButton()
            }
        } content: {
            RaceRingCard(
                lit: plan.stationsOnPace,
                predicted: plan.predictedSeconds,
                goal: plan.goalSeconds,
                headline: "\(onPace) of 8 stations on pace",
                detail: behind.isEmpty ? "Every station is on goal pace." : "\(ListFormatter.localizedString(byJoining: behind)) need work.",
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

// MARK: - Race ring card

/// The signature card: station ring with the predicted finish in the
/// middle, and what is on pace beside it.
struct RaceRingCard: View {
    let lit: [Bool]
    let predicted: Int?
    let goal: Int?
    let headline: String
    let detail: String
    let daysToGo: Int?

    var body: some View {
        Card(padding: 14) {
            HStack(spacing: 14) {
                StationRing(lit: lit, lineWidth: 13) {
                    VStack(spacing: 2) {
                        if let predicted {
                            Text(RaceTime.format(predicted))
                                .font(.system(size: 24, weight: .heavy)).monospacedDigit()
                                .minimumScaleFactor(0.7).lineLimit(1)
                            if let goal {
                                Text("goal \(RaceTime.format(goal))").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                            }
                        } else if let daysToGo {
                            // No prediction yet: the ring is a race countdown.
                            Text("\(max(0, daysToGo))")
                                .font(.system(size: 30, weight: .heavy)).monospacedDigit()
                                .minimumScaleFactor(0.7).lineLimit(1)
                            Text(daysToGo == 1 ? "day to race" : "days to race")
                                .font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                        } else {
                            Text("--").font(.system(size: 24, weight: .heavy))
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .frame(width: 140, height: 140)
                VStack(alignment: .leading, spacing: 8) {
                    Text(headline).font(.system(.headline, weight: .bold))
                    Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let daysToGo, predicted != nil {
                        Pill("\(max(0, daysToGo)) days to go", foreground: Palette.accentText, background: Palette.blueTint)
                            .popIn(delay: 0.7)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Chips

/// Wrapping white-on-gradient chips.
struct FlowChips: View {
    let chips: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chipViews }
            VStack(alignment: .leading, spacing: 6) { chipViews }
        }
    }

    private var chipViews: some View {
        ForEach(chips, id: \.self) { chip in
            Text(chip)
                .font(.system(.footnote, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(.white.opacity(0.18), in: Capsule())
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
