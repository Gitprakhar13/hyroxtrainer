import DesignSystem
import SwiftUI
import WorkoutCore

/// After the last step: the time and where it went, how it felt, and Save.
struct FinishView: View {
    let live: LiveWorkout
    @State private var feel = 1
    @State private var hurt = false
    @State private var isSaving = false

    /// The same three as on the iPhone.
    private let feels = [("Easy", 4), ("Just right", 6), ("Hard", 8)]

    var body: some View {
        let total = live.clock.elapsed(at: .now)
        let totals = live.clock.totals
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                Label("Done", systemImage: "checkmark.circle.fill")
                    .font(Typo.subheadStrong).foregroundStyle(Palette.success)
                HeroNumber(WorkoutClock.text(total))
                row("Runs", totals.runs)
                row("Exercises", totals.exercises)
                row("Changeovers", totals.changeovers)
                row("Rests", totals.rests)

                Text("How did it feel?").font(Typo.headline).padding(.top, Metrics.space2)
                ForEach(feels.indices, id: \.self) { i in
                    Button { withAnimation(Motion.snappy) { feel = i } } label: {
                        HStack {
                            Text(feels[i].0)
                            Spacer()
                            if feel == i { Image(systemName: "checkmark") }
                        }
                    }
                    .buttonStyle(.secondarySmall)
                    .accessibilityAddTraits(feel == i ? .isSelected : [])
                }
                Toggle("Something hurt", isOn: $hurt).font(Typo.subhead)

                Button {
                    isSaving = true
                    Task { await live.save(rpe: feels[feel].1, hurt: hurt) }
                } label: {
                    if isSaving { ProgressView() } else { Text("Save") }
                }
                .buttonStyle(.primary)
                .handGestureShortcut(.primaryAction)
                .disabled(isSaving)
            }
        }
    }

    @ViewBuilder
    private func row(_ name: String, _ seconds: TimeInterval) -> some View {
        if seconds >= 1 {
            HStack {
                Text(name).foregroundStyle(Palette.textSecondary)
                Spacer()
                Text(WorkoutClock.text(seconds)).monospacedDigit()
            }
            .font(Typo.subhead)
            .accessibilityElement(children: .combine)
        }
    }
}
