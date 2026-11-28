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

            SessionHeroCard(
                title: plan.today.title,
                kind: plan.today.kind,
                minutes: plan.today.minutes,
                chips: [plan.today.detail],
                rationale: plan.today.why
            ) {
                workout = WorkoutPlan(sample: plan.today)
            }
            .riseIn(delay: 0.42)

            WeekTiles(days: plan.thisWeek.enumerated().map { i, s in
                DayTile(id: s.id, label: String(s.day.prefix(1)), name: s.day, title: s.title, kind: s.kind,
                        done: s.done, isToday: i == plan.todayIndex)
            })
            .riseIn(delay: 0.48)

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
                        Text(predicted.map(RaceTime.format) ?? "--")
                            .font(.system(size: 24, weight: .heavy)).monospacedDigit()
                            .minimumScaleFactor(0.7).lineLimit(1)
                        if let goal {
                            Text("goal \(RaceTime.format(goal))").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .frame(width: 140, height: 140)
                VStack(alignment: .leading, spacing: 8) {
                    Text(headline).font(.system(.headline, weight: .bold))
                    Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    if let daysToGo {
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

// MARK: - Today's session

/// Gradient card for today's session with its main action.
struct SessionHeroCard: View {
    let title: String
    let kind: TrainingKind
    let minutes: Int
    let chips: [String]
    var rationale: String? = nil
    var actionTitle = "Start Workout"
    var status: String? = nil
    var onStart: () -> Void

    var body: some View {
        GradientCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 22, weight: .bold))
                        .frame(width: 46, height: 46)
                        .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .bobbing()
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Today's session\(minutes > 0 ? " · \(minutes) min" : "")")
                            .font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.onGradientSecondary)
                        Text(title).font(.system(.title2, weight: .heavy))
                    }
                }
                if !chips.isEmpty {
                    FlowChips(chips: chips)
                }
                if let rationale {
                    Label(rationale, systemImage: "lightbulb.fill")
                        .font(Typo.caption).foregroundStyle(Palette.onGradientSecondary)
                }
                if let status {
                    Label(status, systemImage: "checkmark.circle.fill").font(.headline)
                } else {
                    Button(action: onStart) {
                        Label(actionTitle, systemImage: "play.fill")
                    }
                    .buttonStyle(.onGradient)
                }
            }
        }
    }
}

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

// MARK: - Week tiles

struct DayTile: Identifiable {
    var id: String
    /// One letter (M, T, W).
    var label: String
    /// Spoken name (Mon).
    var name: String
    var title: String
    var kind: TrainingKind
    var done: Bool
    var isToday: Bool
}

/// Seven rounded tiles for the week; done days turn green with a check.
struct WeekTiles: View {
    let days: [DayTile]

    var body: some View {
        Card(padding: 12) {
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                    VStack(spacing: 6) {
                        Text(day.label).font(.system(.caption, weight: .bold))
                            .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)
                        Image(systemName: day.done ? "checkmark" : day.kind.symbol)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(day.done ? .white : day.kind.color)
                            .frame(width: 36, height: 36)
                            .background(day.done ? Palette.green : day.kind.tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(day.isToday ? Palette.accent : .clear, lineWidth: 2))
                            .popIn(delay: 0.52 + Double(i) * 0.04)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.name), \(day.title)\(day.done ? ", done" : "")\(day.isToday ? ", today" : "")")
                }
            }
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
