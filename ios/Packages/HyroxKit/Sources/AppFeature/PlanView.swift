import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

struct PlanView: View {
    @Environment(AppModel.self) private var app
    @State private var workout: WorkoutPlan?

    var body: some View {
        if let own = app.plans.activePlan {
            LivePlanView(plan: own)
        } else {
            samplePlan
        }
    }

    private var samplePlan: some View {
        let plan = app.sample
        let due = plan.thisWeek.filter { $0.kind != .rest }
        return Screen(title: "Plan", eyebrow: "Sample · \(plan.raceName)") {
            MakeItMineButton()
        } content: {
            VStack(spacing: Metrics.space4) {
                WeekHeader(
                    phases: plan.phases.map { JourneyPhase(name: $0.name, type: $0.name, firstWeek: $0.weeks.lowerBound, lastWeek: $0.weeks.upperBound) },
                    totalWeeks: plan.totalWeeks, currentWeek: plan.currentWeek, viewingWeek: plan.currentWeek,
                    detail: "\(due.filter(\.done).count) of \(due.count) done")
                WeekList(days: WeekDays.sample(plan), onStart: { _ in workout = WorkoutPlan(sample: plan.today) })
            }
            .riseIn()
        }
        .workoutCover(item: $workout) { running in
            WorkoutView(plan: running) { workout = nil }
        }
    }
}
