import DesignSystem
import HyroxCore
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let own = app.plans.activePlan {
            LiveTodayView(plan: own)
        } else {
            sampleToday
        }
    }

    private var sampleToday: some View {
        let plan = app.sample
        return Screen(title: "Today") {
            Card(background: Palette.ink) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(plan.raceName.uppercased()).font(Typo.micro).foregroundStyle(Palette.textOnDarkSecondary)
                        Text("\(plan.daysToRace()) days to go").font(Typo.title)
                        Text("Goal \(RaceTime.format(plan.goalSeconds)) · Predicted \(RaceTime.format(plan.predictedSeconds))")
                            .font(Typo.caption).foregroundStyle(Palette.textOnDarkSecondary)
                    }
                    Spacer()
                    ZStack {
                        ProgressRing(progress: Double(plan.currentWeek) / Double(plan.totalWeeks), color: Palette.orange, lineWidth: 8)
                        VStack(spacing: 0) {
                            Text("Wk \(plan.currentWeek)").font(.system(size: 15, weight: .heavy))
                            Text("of \(plan.totalWeeks)").font(Typo.micro).foregroundStyle(Palette.textOnDarkSecondary)
                        }
                    }
                    .frame(width: 72, height: 72)
                }
                .foregroundStyle(.white)
            }

            SessionCard(session: plan.today, label: "TODAY")

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("This week").font(Typo.headline)
                        Spacer()
                        Text("\(Int(plan.weekAdherence * 100))% done so far").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                    HStack(spacing: 6) {
                        ForEach(Array(plan.thisWeek.enumerated()), id: \.element.id) { index, session in
                            VStack(spacing: 6) {
                                Text(session.day).font(Typo.micro).foregroundStyle(Palette.textSecondary)
                                ZStack {
                                    Circle().fill(session.done ? session.kind.color : session.kind.tint)
                                    Image(systemName: session.done ? "checkmark" : session.kind.symbol)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(session.done ? .white : session.kind.color)
                                }
                                .frame(width: 36, height: 36)
                                .overlay(Circle().stroke(index == plan.todayIndex ? Palette.ink : .clear, lineWidth: 2))
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(session.day), \(session.title)\(session.done ? ", done" : "")")
                        }
                    }
                }
            }
        }
    }
}

struct SessionCard: View {
    let session: SamplePlan.Session
    var label: String? = nil

    var body: some View {
        Card(background: session.kind.tint) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    KindBadge(session.kind, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        if let label {
                            Text("\(label) · \(session.kind.label.uppercased())").font(Typo.micro).foregroundStyle(session.kind.color)
                        }
                        Text(session.title).font(.system(size: 20, weight: .heavy))
                    }
                    Spacer()
                    if session.minutes > 0 {
                        Text("\(session.minutes) min").font(.system(size: 14, weight: .bold))
                    }
                }
                Text(session.detail).font(Typo.body)
                Label(session.why, systemImage: "lightbulb.fill")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
            .foregroundStyle(Palette.ink)
        }
    }
}
