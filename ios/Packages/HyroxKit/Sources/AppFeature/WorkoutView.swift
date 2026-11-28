import DesignSystem
import HyroxCore
import SwiftUI

/// What "Start Workout" runs: the session's blocks as steps, in order.
struct WorkoutPlan: Identifiable {
    struct Step: Identifiable, Hashable {
        var id: Int
        /// Small tag above the ring ("Round 2 of 4", "Warm-up").
        var tag: String
        var title: String
        var detail: String
        /// Planned length, if known. Fills the ring.
        var seconds: Int?
        var isEasy: Bool
    }

    var id: String
    var title: String
    var kind: TrainingKind
    var targetMinutes: Int
    var steps: [Step]
    /// The planned session the workout is logged against. Nil for the sample plan.
    var session: PlannedSession?

    init(session: PlannedSession) {
        id = session.id.uuidString
        title = session.title
        kind = session.kind
        targetMinutes = session.targetMinutes
        self.session = session
        let blocks = session.blocks.sorted { $0.position < $1.position }
        steps = blocks.enumerated().map { i, b in
            let easy = Self.isEasy(b.label)
            return Step(id: i, tag: "Block \(i + 1) of \(blocks.count)", title: b.label,
                        detail: [b.detail, b.notes ?? ""].filter { !$0.isEmpty }.joined(separator: ". "),
                        seconds: b.durationS, isEasy: easy)
        }
        if steps.isEmpty {
            steps = [Step(id: 0, tag: session.kind.label, title: session.title, detail: "\(session.targetMinutes) min",
                          seconds: session.targetMinutes * 60, isEasy: false)]
        }
    }

    init(sample: SamplePlan.Session) {
        id = "sample-\(sample.id)"
        title = sample.title
        kind = sample.kind
        targetMinutes = sample.minutes
        session = nil
        steps = [
            Step(id: 0, tag: "Step 1 of 3", title: "Warm-up", detail: "Easy jog, leg swings, 2 build-ups", seconds: 600, isEasy: true),
            Step(id: 1, tag: "Main set · step 2 of 3", title: sample.title, detail: sample.detail,
                 seconds: max(sample.minutes - 20, 10) * 60, isEasy: false),
            Step(id: 2, tag: "Step 3 of 3", title: "Cool-down", detail: "Walk, then stretch hips and calves", seconds: 600, isEasy: true),
        ]
    }

    private static func isEasy(_ label: String) -> Bool {
        let l = label.lowercased()
        return l.contains("warm") || l.contains("cool") || l.contains("mobility")
    }
}

/// The live workout (V4): one block at a time on a gradient, a ring that
/// fills over the block's planned time, what's up next, Pause and Next.
/// Finish opens a summary that saves the log.
struct WorkoutView: View {
    let plan: WorkoutPlan
    var onClose: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date.now
    @State private var pausedAt: Date?
    @State private var pausedTotal: TimeInterval = 0
    @State private var stepStartedAt = Date.now
    @State private var current = 0
    @State private var finishedMinutes: Int?
    @State private var confirmEnd = false

    var body: some View {
        ZStack {
            if let minutes = finishedMinutes {
                WorkoutSummary(plan: plan, minutes: minutes, onClose: onClose)
                    .transition(.opacity)
            } else {
                live.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.35), value: finishedMinutes)
    }

    private var live: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let step = plan.steps[current]
            VStack(spacing: 0) {
                HStack {
                    Button { confirmEnd = true } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.16), in: Circle())
                    }
                    .accessibilityLabel("End workout")
                    Spacer()
                    Text(plan.title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Palette.onGradientSecondary)
                    Spacer()
                    Text(Self.clock(elapsed(at: context.date)))
                        .font(.system(.subheadline, weight: .bold)).monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                        .accessibilityLabel("Elapsed time")
                }

                HStack(spacing: 4) {
                    ForEach(plan.steps) { s in
                        Capsule()
                            .fill(.white.opacity(s.id < current ? 1 : s.id == current ? 0.7 : 0.22))
                            .frame(height: 6)
                    }
                }
                .animation(.easeOut(duration: 0.3), value: current)
                .padding(.top, 14)
                .accessibilityHidden(true)

                Spacer(minLength: 12)
                BlockFace(step: step, progress: progress(of: step, at: context.date),
                          remaining: remaining(of: step, at: context.date))
                    .id(step.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(x: 24).combined(with: .opacity),
                        removal: .opacity))
                Spacer(minLength: 12)

                HStack(spacing: 12) {
                    Text("Up next").font(.system(.footnote, weight: .bold)).foregroundStyle(.white.opacity(0.75))
                    Text(current + 1 < plan.steps.count ? "\(plan.steps[current + 1].tag): \(plan.steps[current + 1].title)" : "Finish and log")
                        .font(.system(.subheadline, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.bottom, 18)

                HStack(spacing: 12) {
                    Button(action: togglePause) {
                        Image(systemName: pausedAt == nil ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .bold))
                            .frame(width: 64, height: 64)
                            .background(.white.opacity(0.2), in: Circle())
                    }
                    .accessibilityLabel(pausedAt == nil ? "Pause" : "Resume")
                    Button(action: advance) {
                        HStack(spacing: 8) {
                            Text(isLast ? "Finish" : "Next")
                            Image(systemName: isLast ? "checkmark" : "arrow.right").font(.system(size: 17, weight: .heavy))
                        }
                        .font(.system(size: 19, weight: .heavy))
                        .foregroundStyle(Color(hex: 0x0A5BC4))
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(.white, in: Capsule())
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .background(background(for: step).ignoresSafeArea())
            .animation(.easeOut(duration: 0.4), value: current)
        }
        .sensoryFeedback(.selection, trigger: current)
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Finish and Log It") { finish() }
            Button("Discard Workout", role: .destructive) { onClose() }
            Button("Keep Going", role: .cancel) {}
        }
    }

    // MARK: Logic

    private var isLast: Bool { current == plan.steps.count - 1 }

    private func advance() {
        if isLast { finish(); return }
        withAnimation(reduceMotion ? Motion.reduced : Motion.slide) { current += 1 }
        stepStartedAt = .now
        if pausedAt != nil { togglePause() }
    }

    private func togglePause() {
        if let pausedAt {
            let paused = Date.now.timeIntervalSince(pausedAt)
            pausedTotal += paused
            stepStartedAt = stepStartedAt.addingTimeInterval(paused)
            self.pausedAt = nil
        } else {
            pausedAt = .now
        }
    }

    private func finish() {
        finishedMinutes = max(1, Int((elapsed(at: .now) / 60).rounded()))
    }

    private func elapsed(at date: Date) -> TimeInterval {
        max(0, (pausedAt ?? date).timeIntervalSince(startedAt) - pausedTotal)
    }

    private func spent(at date: Date) -> TimeInterval {
        max(0, (pausedAt ?? date).timeIntervalSince(stepStartedAt))
    }

    private func progress(of step: WorkoutPlan.Step, at date: Date) -> Double {
        guard let seconds = step.seconds, seconds > 0 else { return 0 }
        return min(1, spent(at: date) / Double(seconds))
    }

    private func remaining(of step: WorkoutPlan.Step, at date: Date) -> TimeInterval? {
        step.seconds.map { max(0, Double($0) - spent(at: date)) }
    }

    private func background(for step: WorkoutPlan.Step) -> LinearGradient {
        let (a, b): (UInt32, UInt32) = step.isEasy ? (0x0A4FB8, 0x0A66D8)
            : step.id.isMultiple(of: 2) ? (0x0A66D8, 0x0E8FC9) : (0x0B8478, 0x0FA89A)
        return LinearGradient(colors: [Color(hex: a), Color(hex: b)],
                              startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1))
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The current block: tag, a ring filling over its planned time, and what to do.
private struct BlockFace: View {
    let step: WorkoutPlan.Step
    let progress: Double
    let remaining: TimeInterval?

    var body: some View {
        VStack(spacing: 18) {
            Text(step.tag)
                .font(.system(.subheadline, weight: .bold))
                .padding(.horizontal, 14).frame(minHeight: 30)
                .background(.white.opacity(0.18), in: Capsule())
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: progress)
                VStack(spacing: 2) {
                    Text(remaining.map(WorkoutView.clock) ?? "Go")
                        .font(.system(size: 44, weight: .heavy)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(remaining == nil ? "at your pace" : "left")
                        .font(Typo.subhead).foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(width: 230, height: 230)
            .accessibilityElement(children: .combine)
            VStack(spacing: 6) {
                Text(step.title).font(.system(size: 28, weight: .heavy))
                if !step.detail.isEmpty {
                    Text(step.detail).font(Typo.body).foregroundStyle(Palette.onGradientSecondary)
                }
            }
            .multilineTextAlignment(.center)
        }
    }
}

/// "Workout done!": a burst, stat tiles, how it felt, an optional pain
/// flag, and Save Workout (which logs it and returns to Today).
private struct WorkoutSummary: View {
    let plan: WorkoutPlan
    let minutes: Int
    var onClose: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feel = 1
    @State private var pain = false
    @State private var saving = false
    @State private var burst = false
    @State private var saved = 0

    private let feels = [("Easy", 4), ("Just right", 6), ("Hard", 8)]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                ZStack {
                    ForEach(0..<10, id: \.self) { k in
                        let angle = Double(k) / 10 * 2 * .pi
                        RoundedRectangle(cornerRadius: k.isMultiple(of: 2) ? 2 : 5)
                            .fill([Palette.accent, Palette.teal, Palette.green, Palette.stations[1], Palette.stations[6]][k % 5])
                            .frame(width: 10, height: 10)
                            .offset(x: burst ? cos(angle) * 110 : 0, y: burst ? sin(angle) * 80 : 0)
                            .opacity(burst ? 0 : 1)
                            .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.9).delay(0.12 + Double(k % 3) * 0.04), value: burst)
                    }
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 96))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Palette.green)
                        .popIn()
                }
                .accessibilityHidden(true)
                Text("Workout done!").font(Typo.title).riseIn(delay: 0.38)
                Text("\(plan.title) · \(minutes) min").font(Typo.body).foregroundStyle(Palette.textSecondary).riseIn(delay: 0.44)
            }
            .padding(.top, 48)

            HStack(spacing: 8) {
                stat("\(minutes)", "minutes", Palette.accent, delay: 0.52)
                stat("\(plan.steps.count)", "blocks done", Palette.teal, delay: 0.57)
                stat(minutes <= plan.targetMinutes + 5 ? "On plan" : "+\(minutes - plan.targetMinutes)", "vs \(plan.targetMinutes) min planned",
                     Palette.greenText, delay: 0.62)
            }
            .padding(.top, 26)

            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("How did it feel?").font(.system(.headline, weight: .bold))
                    HStack(spacing: 8) {
                        ForEach(feels.indices, id: \.self) { i in
                            Button(feels[i].0) { withAnimation(Motion.pop) { feel = i } }
                                .font(.system(.subheadline, weight: .bold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(feel == i ? Palette.accentText : Palette.textPrimary)
                                .background(feel == i ? Palette.blueTint : Palette.card, in: Capsule())
                                .overlay(Capsule().stroke(feel == i ? Palette.accent : Palette.fill, lineWidth: 2))
                                .accessibilityAddTraits(feel == i ? .isSelected : [])
                        }
                    }
                    Button(pain ? "Pain noted. Your check-in will suggest easing off." : "Something hurt? Tell us") {
                        pain.toggle()
                    }
                    .font(Typo.subhead)
                    .foregroundStyle(pain ? Palette.greenText : Palette.accentText)
                    .frame(minHeight: 32)
                }
            }
            .padding(.top, 12)
            .riseIn(delay: 0.64)

            if let message = app.plans.errorMessage, saving == false, saved == 0, plan.session != nil {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
                    .padding(.top, 8)
            }

            Spacer()

            VStack(spacing: 4) {
                Button(action: save) {
                    if saving { ProgressView().tint(Palette.onAccent) } else { Text(plan.session == nil ? "Done" : "Save Workout") }
                }
                .buttonStyle(.primary)
                .disabled(saving)
                if plan.session == nil {
                    Text("This is the sample plan. Tap Make It Mine to save your workouts.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .sensoryFeedback(.success, trigger: saved)
        .onAppear { if !reduceMotion { burst = true } }
    }

    private func stat(_ value: String, _ label: String, _ color: Color, delay: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(.title3, weight: .heavy)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(Typo.caption2).foregroundStyle(Palette.textSecondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .popIn(delay: delay)
    }

    private func save() {
        guard let session = plan.session else { onClose(); return }
        saving = true
        let request = CreateLogRequest(sessionId: session.id, status: .completed, durationMinutes: minutes,
                                       rpe: feels[feel].1, painFlag: pain, notes: "")
        Task {
            let ok = await app.plans.log(request)
            saving = false
            if ok {
                saved += 1
                onClose()
            }
        }
    }
}

#Preview {
    let app = AppModel.preview()
    return WorkoutView(plan: WorkoutPlan(sample: SamplePlan.racer().today)) {}.environment(app)
}
