import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutActivity

/// The live workout (V4): one step at a time on a gradient (each rep, each
/// recovery and the rests between exercises), a ring that fills over the
/// step's planned time, what's up next, Pause and Next. Timed steps move on
/// by themselves at 0. Finish opens a summary that saves the log. The same
/// clock shows on the lock screen and in the Dynamic Island (WorkoutRun).
struct WorkoutView: View {
    let plan: WorkoutPlan
    var onClose: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var run: WorkoutRun
    @State private var finishedMinutes: Int?
    @State private var confirmEnd = false

    init(plan: WorkoutPlan, onClose: @escaping () -> Void) {
        self.plan = plan
        self.onClose = onClose
        _run = State(initialValue: WorkoutRun(plan: plan))
    }

    private var current: Int { run.current }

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
        .onAppear {
            app.activeWorkout = run
            run.start()
            run.setBackground(scenePhase == .background)
        }
        .onDisappear {
            run.end()
            if app.activeWorkout === run { app.activeWorkout = nil }
        }
        .onChange(of: scenePhase) { _, phase in run.setBackground(phase == .background) }
        .onChange(of: run.finishRequested) { _, requested in if requested { finish() } }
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
                    ForEach(plan.parts.indices, id: \.self) { i in
                        PartBar(fill: fill(ofPart: i, at: context.date), isCurrent: i == step.part)
                    }
                }
                .animation(.easeOut(duration: 0.3), value: current)
                .padding(.top, 14)
                .accessibilityHidden(true)

                Spacer(minLength: 12)
                BlockFace(step: step, progress: progress(of: step, at: context.date),
                          remaining: remaining(of: step, at: context.date))
                    .sensoryFeedback(.impact(weight: .light), trigger: countdownTick(of: step, at: context.date)) { _, new in
                        new > 0
                    }
                    .id(step.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(x: 24).combined(with: .opacity),
                        removal: .opacity))
                Spacer(minLength: 12)

                HStack(spacing: 12) {
                    Text("Up next").font(.system(.footnote, weight: .bold)).foregroundStyle(.white.opacity(0.75))
                    Text(current + 1 < plan.steps.count ? Self.upNext(plan.steps[current + 1]) : "Finish and log")
                        .font(.system(.subheadline, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.bottom, 18)

                HStack(spacing: 12) {
                    Button(action: togglePause) {
                        Image(systemName: run.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 22, weight: .bold))
                            .frame(width: 64, height: 64)
                            .background(.white.opacity(0.2), in: Circle())
                    }
                    .accessibilityLabel(run.isPaused ? "Resume" : "Pause")
                    Button(action: advance) {
                        HStack(spacing: 8) {
                            Text(nextLabel(step))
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
            .onChange(of: context.date) { _, now in catchUp(to: now) }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: current)
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Finish and Log It") { finish() }
            Button("Discard Workout", role: .destructive) { onClose() }
            Button("Keep Going", role: .cancel) {}
        }
    }

    // MARK: Logic

    private var isLast: Bool { run.isLast }

    private func nextLabel(_ step: WorkoutPlan.Step) -> String {
        if isLast { return "Finish" }
        if step.isBreak { return "Skip rest" }
        return step.seconds == nil ? "Done" : "Next"
    }

    /// "Walk · 1:30", "Goblet squat · 10 reps", "Breathe · 0:30".
    static func upNext(_ step: WorkoutPlan.Step) -> String {
        let how = step.seconds.map { clock(TimeInterval($0)) }
            ?? step.amount.map { a in step.amountCaption.map { "\(a) \($0)" } ?? a }
        return [step.title, how].compactMap { $0 }.joined(separator: " · ")
    }

    /// Timed steps move on by themselves (see WorkoutRun.catchUp).
    private func catchUp(to now: Date) {
        withAnimation(reduceMotion ? Motion.reduced : Motion.slide) { _ = run.catchUp(to: now) }
    }

    /// 3, 2, 1 in the last seconds of a timed step (0 otherwise), for a tick.
    private func countdownTick(of step: WorkoutPlan.Step, at date: Date) -> Int {
        guard let left = remaining(of: step, at: date), left > 0, left <= 3 else { return 0 }
        return Int(left.rounded(.up))
    }

    /// How far through an exercise's own steps the workout is (0 to 1).
    private func fill(ofPart part: Int, at date: Date) -> Double {
        let mine = plan.steps.filter { $0.part == part && $0.kind != .rest }
        guard !mine.isEmpty else { return 0 }
        var done = Double(mine.filter { $0.id < current }.count)
        let step = plan.steps[current]
        if step.part == part, step.kind != .rest { done += progress(of: step, at: date) }
        return min(1, done / Double(mine.count))
    }

    private func advance() {
        var last = false
        withAnimation(reduceMotion ? Motion.reduced : Motion.slide) { last = run.advance() }
        if last { finish() }
    }

    private func togglePause() {
        run.togglePause()
    }

    private func finish() {
        guard finishedMinutes == nil else { return }
        run.finish()
        finishedMinutes = max(1, Int((run.elapsed(at: .now) / 60).rounded()))
    }

    private func elapsed(at date: Date) -> TimeInterval { run.elapsed(at: date) }

    private func progress(of step: WorkoutPlan.Step, at date: Date) -> Double { run.progress(of: step, at: date) }

    private func remaining(of step: WorkoutPlan.Step, at date: Date) -> TimeInterval? { run.remaining(of: step, at: date) }

    private func background(for step: WorkoutPlan.Step) -> LinearGradient {
        let (a, b): (UInt32, UInt32) = step.isBreak ? (0x0A4A6E, 0x0B6F8F)
            : step.isEasy ? (0x0A4FB8, 0x0A66D8)
            : step.part.isMultiple(of: 2) ? (0x0A66D8, 0x0E8FC9) : (0x0B8478, 0x0FA89A)
        return LinearGradient(colors: [Color(hex: a), Color(hex: b)],
                              startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1))
    }

    static func clock(_ seconds: TimeInterval) -> String {
        WorkoutActivityAttributes.clock(seconds)
    }
}

/// One exercise's segment of the top bar, filling as its reps go by.
private struct PartBar: View {
    let fill: Double
    let isCurrent: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(isCurrent ? 0.35 : 0.22))
                Capsule().fill(.white).frame(width: geo.size.width * fill)
                    .animation(.linear(duration: 1), value: fill)
            }
        }
        .frame(height: 6)
    }
}

/// The current step: tag, a ring filling over its planned time, and what to do.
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
                    Text(remaining.map(WorkoutView.clock) ?? step.amount ?? "Go")
                        .font(.system(size: 44, weight: .heavy)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                    Text(remaining != nil ? "left" : step.amountCaption ?? "at your pace")
                        .font(Typo.subhead).foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 24)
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
                stat("\(plan.parts.count)", plan.parts.count == 1 ? "exercise" : "exercises", Palette.teal, delay: 0.57)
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
