import DesignSystem
import HyroxCore
import SwiftUI

struct PlanView: View {
    @Environment(AppModel.self) private var app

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
            JourneyCard(
                phases: plan.phases.map { JourneyPhase(name: $0.name, type: $0.name, firstWeek: $0.weeks.lowerBound, lastWeek: $0.weeks.upperBound) },
                totalWeeks: plan.totalWeeks,
                currentWeek: plan.currentWeek
            )
            .riseIn()

            SectionTitle(title: "This week", detail: "\(due.filter(\.done).count) of \(due.count) done")

            VStack(spacing: Metrics.rowSpacing) {
                ForEach(Array(plan.thisWeek.enumerated()), id: \.element.id) { i, session in
                    SessionRowView(
                        kind: session.kind,
                        title: session.title,
                        subtitle: "\(session.day) · \(session.detail)",
                        isDone: session.done,
                        isToday: i == plan.todayIndex
                    )
                    .riseIn(i)
                }
            }
        }
    }
}
