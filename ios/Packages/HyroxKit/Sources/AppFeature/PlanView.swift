import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

struct PlanView: View {
    @Environment(AppModel.self) private var app
    @State private var open: SamplePlan.Session?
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
            JourneyCard(
                phases: plan.phases.map { JourneyPhase(name: $0.name, type: $0.name, firstWeek: $0.weeks.lowerBound, lastWeek: $0.weeks.upperBound) },
                totalWeeks: plan.totalWeeks,
                currentWeek: plan.currentWeek
            )
            .riseIn()

            SectionTitle(title: "This week", detail: "\(due.filter(\.done).count) of \(due.count) done")

            VStack(spacing: Metrics.rowSpacing) {
                ForEach(Array(plan.thisWeek.enumerated()), id: \.element.id) { i, session in
                    Button { if session.kind != .rest { open = session } } label: {
                        SessionRowView(
                            kind: session.kind,
                            title: session.title,
                            subtitle: "\(session.day) · \(session.detail)",
                            isDone: session.done,
                            isToday: i == plan.todayIndex
                        )
                    }
                    .buttonStyle(.plain)
                    .riseIn(i)
                }
            }
        }
        .sheet(item: $open) { session in
            let isToday = session.id == plan.today.id
            SessionSheet(
                model: SessionSheetModel(
                    id: session.id, title: session.title, kind: session.kind, dayLabel: session.day,
                    minutes: session.minutes, rpe: nil, moves: Self.sampleMoves(session), why: session.why,
                    canStart: isToday && !session.done, moveOptions: [], canEdit: false),
                onStart: {
                    open = nil
                    workout = WorkoutPlan(sample: session)
                },
                onMove: { _ in }, onSkip: { _ in }, onClose: { open = nil })
        }
        .workoutCover(item: $workout) { running in
            WorkoutView(plan: running) { workout = nil }
        }
    }

    /// The sample has one line per session; show the moves it names.
    static func sampleMoves(_ s: SamplePlan.Session) -> [MoveCard] {
        let known: [(String, String, String)] = [
            ("run", "Run", "run"), ("km", "Run", "run"), ("squat", "Back squat", "back_squat"), ("rdl", "Romanian deadlift", "romanian_deadlift"),
            ("sled push", "Sled push", "sled_push"), ("sled", "Sled push", "sled_push"), ("wall ball", "Wall balls", "wall_balls"),
            ("row", "Row", "row"), ("skierg", "SkiErg", "skierg"), ("lunge", "Sandbag lunges", "sandbag_lunges"),
            ("burpee", "Burpee broad jumps", "burpee_broad_jump"), ("carry", "Farmers carry", "farmers_carry"),
        ]
        let text = (s.title + " " + s.detail).lowercased()
        var seen = Set<String>()
        let moves = known.filter { text.contains($0.0) }.compactMap { k -> MoveCard? in
            guard seen.insert(k.2).inserted else { return nil }
            return MoveCard(id: k.2, name: k.1, amount: s.detail, target: nil, exerciseID: k.2,
                            kind: k.2 == "run" ? .run : s.kind)
        }
        return moves.isEmpty ? [MoveCard(id: s.id, name: s.title, amount: s.detail, target: nil, exerciseID: nil, kind: s.kind)] : moves
    }
}
