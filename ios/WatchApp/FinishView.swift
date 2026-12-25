import DesignSystem
import SwiftUI
import WorkoutCore

/// Done, on the main colour like the iPhone's: the track closes around the
/// time, then where the time went, how it felt, and Save.
struct FinishView: View {
    let live: LiveWorkout
    /// Opens at the bottom, for pictures of the lower half.
    var startsAtSave = false
    @State private var feel = 1
    @State private var hurt = false
    @State private var isSaving = false
    @State private var drawn = false

    /// The same three as on the iPhone (Feel).
    private let feels = [("Easy", 4), ("Just right", 6), ("Hard", 8)]

    var body: some View {
        let clock = live.clock
        let isPartial = clock.partsDone < clock.plan.parts.count
        ScrollView {
            VStack(spacing: Metrics.space3) {
                TrackRing(clock.plan.track { $0 < clock.partsDone ? 1 : 0 }, drawn: drawn) {
                    VStack(spacing: 0) {
                        Text(isPartial ? "Part done" : "Done").font(Typo.subheadStrong)
                        Text(WorkoutClock.text(clock.elapsed(at: .now)))
                            .font(Typo.numberLarge).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, Metrics.space6)
                    .accessibilityElement(children: .combine)
                }
                .containerRelativeFrame(.horizontal) { width, _ in width * 0.8 }
                .aspectRatio(1, contentMode: .fit)
                .onAppear { drawn = true }

                VStack(spacing: Metrics.space1) {
                    row("Runs", clock.totals.runs)
                    row("Exercises", clock.totals.exercises)
                    row("Changeovers", clock.totals.changeovers)
                    row("Rests", clock.totals.rests)
                }

                VStack(alignment: .leading, spacing: Metrics.space2) {
                    Text("How did it feel?").font(Typo.headline)
                    ForEach(feels.indices, id: \.self) { i in
                        Button { withAnimation(Motion.snappy) { feel = i } } label: {
                            HStack {
                                Text(feels[i].0)
                                Spacer()
                                if feel == i { Image(systemName: "checkmark") }
                            }
                            .padding(.horizontal, Metrics.space4)
                        }
                        // Save stays the only white button.
                        .buttonStyle(.onHeroSecondary)
                        .overlay { if feel == i { Capsule().stroke(Palette.onHero, lineWidth: 2) } }
                        .accessibilityAddTraits(feel == i ? .isSelected : [])
                    }
                    Toggle(isOn: $hurt) { Text("Something hurt").lineLimit(1).minimumScaleFactor(0.7) }.font(Typo.subhead)
                }

                Button {
                    isSaving = true
                    Task { await live.save(rpe: feels[feel].1, hurt: hurt) }
                } label: {
                    if isSaving { ProgressView().tint(Palette.onHeroLabel) } else { Text("Save Workout") }
                }
                .buttonStyle(.onHero)
                .handGestureShortcut(.primaryAction)
                .disabled(isSaving)
            }
            .padding(.horizontal, Metrics.space2)
        }
        .defaultScrollAnchor(startsAtSave ? .bottom : .top)
        .foregroundStyle(Palette.onHero)
        .containerBackground(Palette.hero, for: .navigation)
        .watchClockShade()
    }

    @ViewBuilder
    private func row(_ name: String, _ seconds: TimeInterval) -> some View {
        if seconds >= 1 {
            HStack {
                Text(name).foregroundStyle(Palette.onHeroSecondary)
                Spacer()
                Text(WorkoutClock.text(seconds)).monospacedDigit()
            }
            .font(Typo.subhead)
            .accessibilityElement(children: .combine)
        }
    }
}
