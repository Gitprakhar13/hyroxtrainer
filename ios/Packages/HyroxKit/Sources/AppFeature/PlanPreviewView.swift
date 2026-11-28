import DesignSystem
import HyroxCore
import SwiftUI

/// The generated draft, before the person accepts it: the journey, what a
/// week looks like, the segment targets and the predicted time.
struct PlanPreviewView: View {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    var onAccept: () -> Void
    var onBack: () -> Void
    @State private var accepting = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Your plan is ready").font(Typo.title).padding(.top, 8)
                    PlanHeroCard(plan: plan)
                    JourneyCard(plan: plan, currentWeek: nil)
                    if let week = plan.weeks.first {
                        Text("Week 1 · \(plan.phase(ofWeek: 1)?.name ?? "")").font(Typo.headline).padding(.top, 4)
                        ForEach(week.sessions) { session in
                            PlannedSessionRow(session: session)
                        }
                    }
                    if let targets = plan.targets {
                        TargetsCard(targets: targets, prediction: plan.prediction)
                    }
                    if let message = app.plans.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(Typo.caption).foregroundStyle(Palette.orangeDeep)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
            }
            VStack(spacing: 8) {
                Button {
                    accepting = true
                    onAccept()
                } label: {
                    if accepting && app.plans.errorMessage == nil { ProgressView() } else { Text("Start this plan") }
                }
                .buttonStyle(.primary)
                Button("Change my answers", action: onBack)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textSecondary)
            }
            .padding(Metrics.gutter)
            .background(Palette.groundLight)
        }
    }
}

/// Dark summary card: name, weeks, race countdown, goal and prediction.
struct PlanHeroCard: View {
    let plan: PlanTree
    var daysToRace: Int? = nil

    var body: some View {
        Card(background: Palette.ink) {
            VStack(alignment: .leading, spacing: 6) {
                Text(plan.name.uppercased()).font(Typo.micro).foregroundStyle(Palette.textOnDarkSecondary)
                if let daysToRace {
                    Text("\(max(0, daysToRace)) days to go").font(Typo.title)
                } else {
                    Text("\(plan.weeks.count) weeks").font(Typo.title)
                }
                Text(subtitle).font(Typo.caption).foregroundStyle(Palette.textOnDarkSecondary)
            }
            .foregroundStyle(.white)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let race = plan.goal?.raceDate {
            parts.append("Race \(race.date().formatted(date: .abbreviated, time: .omitted))")
        }
        if let goal = plan.goal?.targetSeconds { parts.append("Goal \(RaceTime.format(goal))") }
        else { parts.append(plan.tier == "finisher" ? "Goal: finish strong" : "") }
        if let predicted = plan.prediction?.totalSeconds { parts.append("Predicted \(RaceTime.format(predicted))") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Base, build, peak, taper as a bar sized by weeks.
struct JourneyCard: View {
    let plan: PlanTree
    let currentWeek: Int?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(plan.weeks.count)-week journey").font(Typo.headline)
                HStack(spacing: 4) {
                    ForEach(plan.phases) { phase in
                        let isNow = currentWeek.map { $0 >= phase.firstWeek && $0 <= phase.lastWeek } ?? false
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(isNow ? Palette.orange : Palette.line).frame(height: 8)
                            Text(phase.name).font(.system(size: 13, weight: isNow ? .heavy : .semibold))
                            Text("Wk \(phase.firstWeek)-\(phase.lastWeek)").font(Typo.micro).foregroundStyle(Palette.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(Double(phase.lastWeek - phase.firstWeek + 1))
                    }
                }
            }
        }
    }
}

/// Per-segment race budget from the goal-time model, with predicted gaps.
struct TargetsCard: View {
    let targets: SegmentTargets
    let prediction: Prediction?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Race targets").font(Typo.headline)
                row("Running, 8 x 1 km", seconds: targets.runSeconds.reduce(0, +),
                    gap: prediction.map { $0.runSeconds.reduce(0, +) - targets.runSeconds.reduce(0, +) })
                ForEach(Array(Stations.names.enumerated()), id: \.offset) { i, name in
                    if i < targets.stationSeconds.count {
                        row(name, seconds: targets.stationSeconds[i], gap: prediction?.stationGapSeconds?[safe: i])
                    }
                }
                row("Roxzone", seconds: targets.roxzoneSeconds, gap: nil)
                if prediction == nil {
                    Text("Add a 5 km time in Profile to see where you'd gain the most time.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
        }
    }

    private func row(_ name: String, seconds: Int, gap: Int?) -> some View {
        HStack {
            Text(name).font(Typo.body)
            Spacer()
            if let gap, gap > 0 {
                Text("+\(Pace.format(gap))").font(Typo.caption).foregroundStyle(Palette.orangeDeep)
                    .accessibilityLabel("\(gap) seconds to find")
            }
            Text(seconds >= 3600 ? RaceTime.format(seconds) : Pace.format(seconds))
                .font(.system(size: 15, weight: .bold)).monospacedDigit()
        }
    }
}

/// One planned session as a list row.
struct PlannedSessionRow: View {
    let session: PlannedSession
    var isDone = false

    var body: some View {
        HStack(spacing: 12) {
            Text(session.scheduledOn.weekdayShort()).font(.system(size: 13, weight: .heavy)).frame(width: 34, alignment: .leading)
            KindBadge(session.kind, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title).font(.system(size: 15, weight: .bold))
                    .strikethrough(session.status == .skipped)
                Text(session.status == .skipped ? "Skipped" : "\(session.targetMinutes) min · \(session.summary)")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(2)
            }
            Spacer()
            if isDone {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.teal).accessibilityLabel("Done")
            } else if session.isKey {
                Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(Palette.orange).accessibilityLabel("Key session")
            }
        }
        .padding(12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
