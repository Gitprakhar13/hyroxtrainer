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
        return Screen(title: "Plan") {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(plan.totalWeeks)-week journey").font(Typo.headline)
                    HStack(spacing: 4) {
                        ForEach(plan.phases) { phase in
                            let isNow = phase.weeks.contains(plan.currentWeek)
                            VStack(alignment: .leading, spacing: 4) {
                                Capsule()
                                    .fill(isNow ? Palette.orange : Palette.line)
                                    .frame(height: 8)
                                Text(phase.name).font(.system(size: 13, weight: isNow ? .heavy : .semibold))
                                Text("Wk \(phase.weeks.lowerBound)-\(phase.weeks.upperBound)")
                                    .font(Typo.micro).foregroundStyle(Palette.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(Double(phase.weeks.count))
                        }
                    }
                }
            }

            Text("Week \(plan.currentWeek) · \(plan.currentPhase?.name ?? "")")
                .font(Typo.headline)
                .padding(.top, 4)

            ForEach(plan.thisWeek) { session in
                HStack(spacing: 12) {
                    Text(session.day).font(.system(size: 13, weight: .heavy)).frame(width: 34, alignment: .leading)
                    KindBadge(session.kind, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.title).font(.system(size: 15, weight: .bold))
                        Text(session.detail).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    if session.done {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.teal)
                            .accessibilityLabel("Done")
                    }
                }
                .padding(12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }
}
