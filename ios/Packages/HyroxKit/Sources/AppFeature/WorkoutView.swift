import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutActivity
import WorkoutCore

/// The live workout: one step at a time (each rep, each recovery and the
/// rests between exercises). The moving figure fills the top half and melts
/// into the clock. The big number is what ends the step: reps, metres or time
/// left. The blend rises up the screen over a timed step, which moves on by
/// itself at 0. A voice says it all too (WorkoutRun), so nobody has to look.
/// Holding Finish opens a summary that saves the log. The same clock shows on
/// the lock screen and in the Dynamic Island.
struct WorkoutView: View {
    var onClose: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var run: WorkoutRun
    @State private var finishedMinutes: Int?
    @State private var confirmEnd = false

    init(plan: WorkoutPlan, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _run = State(initialValue: WorkoutRun(plan: plan))
    }

    /// The run's own copy, which knows about added rest.
    private var plan: WorkoutPlan { run.plan }
    private var current: Int { run.current }

    var body: some View {
        ZStack {
            if let minutes = finishedMinutes {
                WorkoutSummary(plan: plan, minutes: minutes, run: run, partsDone: partsDone, onClose: onClose)
                    .transition(.opacity)
            } else {
                live.transition(.opacity)
            }
        }
        .animation(Motion.smooth, value: finishedMinutes)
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
            let words = plan.words(at: current)
            VStack(spacing: 0) {
                HStack(spacing: Metrics.space3) {
                    Button { confirmEnd = true } label: { RoundIcon("xmark") }
                        .accessibilityLabel("End workout")
                    VStack(spacing: 0) {
                        Text(plan.title).font(Typo.subhead).lineLimit(1)
                        Text(Self.clock(elapsed(at: context.date)))
                            .font(Typo.subheadStrong).monospacedDigit()
                            .accessibilityLabel("Elapsed time")
                            .accessibilityValue(Self.clock(elapsed(at: context.date)))
                    }
                    .frame(maxWidth: .infinity)
                    SoundMenu()
                }

                TrackLine(plan.track { fill(ofPart: $0, at: context.date) }, current: step.part)
                    .animation(Motion.smooth, value: current)
                    .padding(.top, Metrics.space3)
                    .accessibilityHidden(true)

                GeometryReader { geo in
                    // The figure gives way first when the words need the room.
                    ViewThatFits(in: .vertical) {
                        ForEach([0.55, 0.42, 0.28, 0], id: \.self) { share in
                            StepFace(step: step, words: words, figureSize: min(Metrics.figureScene, geo.size.height * share),
                                     remaining: remaining(of: step, at: context.date), spent: run.spent(at: context.date), isPaused: run.isPaused) {
                                extras(step)
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .sensoryFeedback(.impact(weight: .light), trigger: countdownTick(of: step, at: context.date)) { _, new in
                    new > 0
                }
                .id(step.id)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(x: 24).combined(with: .opacity),
                    removal: .opacity))

                if step.kind != .rest || step.isGetReady {
                    (Text("Up next ") + Text(current + 1 < plan.steps.count ? Self.upNext(plan.steps[current + 1]) : "Finish and log")
                        .font(Typo.subheadStrong))
                        .font(Typo.subhead).lineLimit(1)
                        .padding(.vertical, Metrics.space3)
                } else {
                    Text("Starts by itself when the rest ends").font(Typo.subhead).padding(.vertical, Metrics.space3)
                }

                HStack(spacing: Metrics.space3) {
                    Button(action: goBack) { RoundIcon("arrow.left", size: Metrics.workoutButton) }
                        .accessibilityLabel("Previous step")
                        .disabled(!run.canGoBack)
                        .opacity(run.canGoBack ? 1 : 0.4)
                    Button(action: togglePause) { RoundIcon(run.isPaused ? "play.fill" : "pause.fill", size: Metrics.workoutButton) }
                        .accessibilityLabel(run.isPaused ? "Resume" : "Pause")
                    if isLast {
                        HoldButton("Hold to Finish", spoken: "Finish", action: advance)
                    } else {
                        Button(action: advance) {
                            Text(words.action).lineLimit(1)
                                .font(Typo.title)
                                .foregroundStyle(Palette.hero)
                                .frame(maxWidth: .infinity, minHeight: Metrics.workoutButton)
                                .background(Palette.onHero, in: Capsule())
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, Metrics.space2)
            .padding(.bottom, Metrics.space5)
            .background { SceneBackground(progress: step.seconds == nil ? 1 : progress(of: step, at: context.date), step: step.id).ignoresSafeArea() }
            .animation(Motion.smooth, value: current)
            .onChange(of: context.date) { _, now in catchUp(to: now) }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: current)
        // A rest about to end, halfway through a hold.
        .sensoryFeedback(.warning, trigger: run.taps)
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Finish and Log It") { finish(completed: run.isLast) }
            Button("Discard Workout", role: .destructive) { onClose() }
            Button("Keep Going", role: .cancel) {}
        }
    }

    /// What a rest offers: more of it, and the reps of the set just done.
    @ViewBuilder
    private func extras(_ step: WorkoutPlan.Step) -> some View {
        if step.isBreak, let set = run.clock.lastCounted, let reps = run.clock.reps(of: set) {
            RepsDone(reps: reps) { run.setReps($0, of: set) }
        }
        if step.kind == .rest, !step.isGetReady {
            Button { run.addRest() } label: { Text("+30 Seconds").padding(.horizontal, Metrics.space5) }
                .buttonStyle(.onHeroSecondary).fixedSize()
                .accessibilityLabel("30 more seconds of rest")
        }
    }

    // MARK: Logic

    private var isLast: Bool { run.isLast }

    /// "Walk · 1:30", "Goblet squat · 10 reps", "Rest · 0:30".
    static func upNext(_ step: WorkoutPlan.Step) -> String {
        if step.kind == .changeover { return step.title }
        // The words beside it already say "Up next".
        if step.isGetReady { return step.title.replacingOccurrences(of: "Next: ", with: "") }
        return [step.title, step.howMuch].compactMap { $0 }.joined(separator: " · ")
    }

    /// Timed steps move on by themselves (see WorkoutRun.catchUp).
    private func catchUp(to now: Date) {
        withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { _ = run.catchUp(to: now) }
    }

    /// 3, 2, 1 in the last seconds of a timed step (0 otherwise), for a tick.
    private func countdownTick(of step: WorkoutPlan.Step, at date: Date) -> Int {
        guard let left = remaining(of: step, at: date), left > 0, left <= 3 else { return 0 }
        return Int(left.rounded(.up))
    }

    /// How far through an exercise's own steps the workout is (0 to 1).
    private func fill(ofPart part: Int, at date: Date) -> Double {
        let mine = plan.steps.filter { $0.part == part && $0.isPartOfExercise }
        guard !mine.isEmpty else { return 0 }
        var done = Double(mine.filter { $0.id < current }.count)
        let step = plan.steps[current]
        if step.part == part, step.isPartOfExercise { done += progress(of: step, at: date) }
        return min(1, done / Double(mine.count))
    }

    private func advance() {
        var last = false
        withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { last = run.advance() }
        if last { finish() }
    }

    private func goBack() {
        withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { run.goBack() }
    }

    private func togglePause() {
        run.togglePause()
    }

    /// Exercises seen through to their last step, or all of them once the
    /// workout ran to its end.
    private var partsDone: Int {
        guard run.clock.splits.last?.completed == false else { return plan.parts.count }
        return plan.parts.indices.filter { part in
            plan.steps.last { $0.part == part && $0.isPartOfExercise }.map { $0.id < current } ?? false
        }.count
    }

    private func finish(completed: Bool = true) {
        guard finishedMinutes == nil else { return }
        run.finish(completed: completed)
        finishedMinutes = max(1, Int((run.elapsed(at: .now) / 60).rounded()))
    }

    private func elapsed(at date: Date) -> TimeInterval { run.elapsed(at: date) }

    private func progress(of step: WorkoutPlan.Step, at date: Date) -> Double { run.progress(of: step, at: date) }

    private func remaining(of step: WorkoutPlan.Step, at date: Date) -> TimeInterval? { run.remaining(of: step, at: date) }

    static func clock(_ seconds: TimeInterval) -> String {
        WorkoutActivityAttributes.clock(seconds)
    }
}

/// The blend that rises behind a step as its time goes by, with a light
/// behind the figure. A step without a time has the blend over the whole
/// screen. Every edge is soft, so no line runs through the words.
private struct SceneBackground: View {
    let progress: Double
    /// A new step starts from the bottom again.
    let step: Int
    private static let soft: CGFloat = 160

    var body: some View {
        GeometryReader { geo in
            Palette.heroDeep
                .overlay(alignment: .bottom) {
                    // Slides up whole, so its soft edge stays soft from the first second.
                    ScreenColor.blue.top
                        .frame(height: geo.size.height + Self.soft)
                        .mask {
                            VStack(spacing: 0) {
                                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.soft)
                                Color.black
                            }
                        }
                        .offset(y: (geo.size.height + Self.soft) * (1 - progress))
                        .animation(Motion.tick, value: progress)
                        .id(step)
                        .transition(.opacity)
                }
                .overlay(alignment: .top) {
                    ScreenColor.blue.top
                        .overlay {
                            RadialGradient(colors: [Palette.onHero.opacity(0.3), Palette.onHero.opacity(0)],
                                           center: .center, startRadius: 0, endRadius: geo.size.width * 0.55)
                        }
                        .frame(height: geo.size.height * 0.6)
                        .mask { LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                               startPoint: .top, endPoint: .bottom) }
                }
                .clipped()
        }
        .accessibilityHidden(true)
    }
}

/// The step on now: the figure doing it, the one number that ends it, its
/// name, and one line on how.
private struct StepFace<Extras: View>: View {
    let step: WorkoutPlan.Step
    let words: StepWords
    let figureSize: CGFloat
    let remaining: TimeInterval?
    let spent: TimeInterval
    let isPaused: Bool
    @ViewBuilder let extras: Extras
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 96

    /// A changeover counts up. Other steps count down or show their amount.
    private var number: String {
        step.kind == .changeover ? WorkoutView.clock(spent) : remaining.map(WorkoutView.clock) ?? step.amount ?? "Go"
    }

    var body: some View {
        VStack(spacing: Metrics.space2) {
            if figureSize > 0, let figure = MoveFigure(onHero: words.figure, size: figureSize) { figure }
            VStack(spacing: 0) {
                Text(number)
                    .font(.system(size: numberSize, weight: .bold)) // fixed art: read from the floor, at arm's length
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.4)
                    .contentTransition(.numericText())
                if isPaused {
                    Label("Paused", systemImage: "pause.fill").font(Typo.headline)
                } else if !words.caption.isEmpty {
                    Text(words.caption).font(Typo.body)
                }
            }
            .accessibilityElement(children: .combine)
            VStack(spacing: Metrics.space1) {
                Text(words.title).font(Typo.largeTitle)
                if !words.dose.isEmpty { Text(words.dose).font(Typo.body) }
                if !words.cue.isEmpty { Text(words.cue).font(Typo.body) }
                // Recorded quietly, never as something to beat.
                if step.kind == .work, step.seconds == nil {
                    Text("\(WorkoutView.clock(spent)) so far").font(Typo.subhead).monospacedDigit()
                }
            }
            extras
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A round button on the blend.
private struct RoundIcon: View {
    let name: String
    let size: CGFloat

    init(_ name: String, size: CGFloat = Metrics.hitTarget) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image(systemName: name).font(size > Metrics.hitTarget ? Typo.title : Typo.headline)
            .frame(width: size, height: size)
            .background(Palette.onHeroFill, in: Circle())
    }
}

/// "You did 30 reps", with a minus and a plus. Right already for most sets, so
/// it can be left alone.
private struct RepsDone: View {
    let reps: Int
    var onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: Metrics.space4) {
            Button { onChange(reps - 1) } label: { RoundIcon("minus") }.disabled(reps <= 0)
            (Text("You did ") + Text("\(reps) \(reps == 1 ? "rep" : "reps")").font(Typo.headline))
                .font(Typo.body).monospacedDigit()
            Button { onChange(reps + 1) } label: { RoundIcon("plus") }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reps you did")
        .accessibilityValue("\(reps)")
        .accessibilityAdjustableAction { direction in
            onChange(max(0, reps + (direction == .increment ? 1 : -1)))
        }
    }
}

/// How much the guide says, and whether it goes on with the phone locked.
private struct SoundMenu: View {
    #if os(iOS)
    @AppStorage(WorkoutAudio.Setting.level) private var level = VoiceLevel.standard
    @AppStorage(WorkoutAudio.Setting.outLoud) private var outLoud = false
    @AppStorage(WorkoutKeeper.setting) private var keepsGoing = false
    @State private var isRefused = false

    var body: some View {
        Menu {
            Picker("Voice", selection: $level) {
                ForEach(VoiceLevel.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Section("The voice plays in your headphones") {
                Toggle("Also Out Loud", isOn: $outLoud)
            }
            if WorkoutKeeper.isSupported {
                Section("Moves on by itself from your next workout") {
                    Toggle("Keep Going When Locked", isOn: Binding(get: { keepsGoing }, set: turnKeepGoing))
                }
            }
        } label: {
            RoundIcon(level == .off ? "speaker.slash.fill" : "speaker.wave.2.fill")
        }
        .accessibilityLabel("Voice")
        .accessibilityValue(level.title)
        .alert("Allow it in Apple Health", isPresented: $isRefused) {
            Button("OK") {}
        } message: {
            Text("In the Health app, tap your picture, then Apps, and let HyroxTrainer add workouts. It only uses this to keep going while your phone is locked, and saves nothing.")
        }
    }

    private func turnKeepGoing(_ on: Bool) {
        guard on else { keepsGoing = false; return }
        Task {
            keepsGoing = await WorkoutKeeper.shared.askPermission()
            isRefused = !keepsGoing
        }
    }
    #else
    var body: some View { Color.clear.frame(width: Metrics.hitTarget, height: Metrics.hitTarget) }
    #endif
}

/// Finish can't be undone by a stray tap: hold it while it fills, under a
/// second. VoiceOver and Switch Control finish with one press.
private struct HoldButton: View {
    static let seconds = 0.8
    let title: String
    let spoken: String
    let action: () -> Void
    @State private var holding = false
    @State private var done = 0

    init(_ title: String, spoken: String, action: @escaping () -> Void) {
        self.title = title
        self.spoken = spoken
        self.action = action
    }

    var body: some View {
        Text(title)
            .font(Typo.headline)
            .foregroundStyle(Palette.hero)
            .frame(maxWidth: .infinity, minHeight: Metrics.workoutButton)
            .background {
                GeometryReader { geo in
                    Palette.onHero
                        .overlay(alignment: .leading) {
                            Palette.heroRise.opacity(0.35)
                                .frame(width: holding ? geo.size.width : 0)
                                .animation(holding ? Motion.hold : Motion.snappy, value: holding)
                        }
                }
                .clipShape(Capsule())
            }
            .scaleEffect(holding ? 0.98 : 1)
            .animation(Motion.snappy, value: holding)
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: Self.seconds, maximumDistance: 60) {
                done += 1
                action()
            } onPressingChanged: { holding = $0 }
            .sensoryFeedback(.impact(weight: .heavy), trigger: done)
            .accessibilityElement()
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

private extension WorkoutPlan {
    /// The session as a track: runs are thin, everything else is thick.
    func track(_ fill: (Int) -> Double) -> [TrackPart] {
        parts.indices.map { i in
            TrackPart(isRun: steps.contains { $0.part == i && $0.exerciseID == "run" }, fill: fill(i))
        }
    }
}

/// Done: the whole screen is electric blue. The track closes part by part,
/// the time lands in the middle, three facts sit under it. Then how it felt,
/// an optional pain flag, and Save Workout (which logs it).
private struct WorkoutSummary: View {
    let plan: WorkoutPlan
    let minutes: Int
    let run: WorkoutRun
    /// How many exercises were finished. Fewer than planned when ended early.
    let partsDone: Int
    var onClose: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feel = Feel.justRight
    @State private var pain = false
    @State private var saving = false
    @State private var landed = false
    @State private var saved = 0

    var body: some View {
        VStack(spacing: Metrics.space4) {
            HStack {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(Typo.subhead)
                Spacer()
                ShareLink(item: shareImage, preview: SharePreview("My workout", image: shareImage)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(Typo.subheadStrong)
                        .padding(.horizontal, Metrics.space4)
                        .frame(minHeight: Metrics.smallButtonHeight)
                        .foregroundStyle(Palette.hero)
                        .background(Palette.onHero, in: Capsule())
                        .contentShape(Rectangle().inset(by: -Metrics.space1))
                }
            }
            .padding(.top, Metrics.space2)

            Spacer(minLength: 0)
            FinishPoster(poster: poster, drawn: landed)
            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: Metrics.space2) {
                // The last set has no rest after it to put its reps right in.
                if let set = run.clock.lastCounted, let reps = run.clock.reps(of: set) {
                    Stepper(value: Binding(get: { reps }, set: { run.setReps($0, of: set) }), in: 0...999) {
                        Text("Your last set: \(reps) \(reps == 1 ? "rep" : "reps")").font(Typo.body).monospacedDigit()
                    }
                }
                Text("How did it feel?").font(Typo.headline)
                FeelPicker(feel: $feel)
                Button(pain ? "Pain noted. Your check-in will suggest easing off." : "Something hurt? Tell us") { pain.toggle() }
                    .font(Typo.subhead)
                    .foregroundStyle(Palette.accentText)
                    .frame(minHeight: Metrics.hitTarget)
                if let message = app.plans.errorMessage, saving == false, saved == 0, plan.session != nil {
                    Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
                }
                Button(action: save) {
                    if saving { ProgressView().tint(Palette.onAccent) } else { Text(plan.session == nil ? "Done" : "Save Workout") }
                }
                .buttonStyle(.primary)
                .disabled(saving)
                if plan.session == nil {
                    Text("This is the sample plan. Tap Make It Mine to save your workouts.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(Metrics.space4)
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.bottom, Metrics.space3)
        .foregroundStyle(Palette.onHero)
        .background(ScreenColor.blue.top, ignoresSafeAreaEdges: .all)
        .sensoryFeedback(.success, trigger: saved)
        .sensoryFeedback(.impact(weight: .heavy), trigger: landed)
        .onAppear { withAnimation(reduceMotion ? Motion.reduced : Motion.bouncy) { landed = true } }
    }

    /// Ended before the last exercise: said so, and saved as part of it.
    private var isPartial: Bool { partsDone < plan.parts.count }

    private var poster: FinishPoster.Model {
        let over = minutes - plan.targetMinutes
        var facts = [(isPartial ? "\(partsDone) of \(plan.parts.count)" : "\(plan.parts.count)", plan.parts.count == 1 ? "exercise" : "exercises")]
        facts.append(over > 5 ? ("+\(over)", "minutes over plan") : ("\(plan.targetMinutes)", "minutes planned"))
        if let week = weekLine { facts.append(("\(week.done) of \(week.due)", week.label)) }
        return FinishPoster.Model(word: isPartial ? "PART DONE" : "DONE", minutes: minutes, title: plan.title,
                                  track: plan.track { $0 < partsDone ? 1 : 0 }, facts: facts, milestone: milestone)
    }

    /// Every so often the number of sessions is worth a line.
    private var milestone: String? {
        let total = app.plans.history.count + (plan.session == nil ? 0 : 1)
        return [10, 25, 50, 75, 100, 150, 200, 250, 300].contains(total) ? "That was session number \(total)." : nil
    }

    /// Sessions done (counting this one) and due in the week this one is
    /// planned for, when there's a plan.
    private var weekLine: (done: Int, due: Int, label: String)? {
        guard let session = plan.session, let tree = app.plans.activePlan,
              let week = tree.weeks.first(where: { $0.sessions.contains { $0.id == session.id } }) else { return nil }
        let due = week.sessions.filter { ($0.status == .planned || $0.id == session.id) && $0.kind != .rest && $0.scheduledOn >= week.startDate }
        let done = due.filter { app.plans.isLogged($0.id) || $0.id == session.id }.count
        let isThisWeek = tree.week(for: .today)?.number == week.number
        return due.isEmpty ? nil : (done, due.count, isThisWeek ? "this week" : "in week \(week.number)")
    }

    /// The finish as a poster, for Share.
    @MainActor
    private var shareImage: Image {
        let renderer = ImageRenderer(content: FinishPoster(poster: poster, drawn: true, animated: false)
            .padding(Metrics.space8).frame(width: 360, height: 450).foregroundStyle(Palette.onHero).background(ScreenColor.blue.top))
        renderer.scale = 3
        if let cg = renderer.cgImage { return Image(decorative: cg, scale: 3) }
        return Image(systemName: "photo")
    }

    private func save() {
        guard let session = plan.session else { onClose(); return }
        saving = true
        let request = CreateLogRequest(sessionId: session.id, status: isPartial ? .partial : .completed, durationMinutes: minutes,
                                       rpe: feel.effort, painFlag: pain, notes: "", blockResults: run.clock.results)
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

/// The finish: an outlined word, the track closing around the time, and up to
/// three facts. Also the picture you share.
struct FinishPoster: View {
    struct Model {
        var word: String
        var minutes: Int
        var title: String
        var track: [TrackPart]
        var facts: [(String, String)]
        var milestone: String?
    }

    let poster: Model
    let drawn: Bool
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Metrics.space4) {
            OutlinedWord(poster.word)
            TrackRing(poster.track, drawn: drawn, animated: animated) {
                VStack(spacing: 0) {
                    Text("\(poster.minutes)")
                        .font(.system(size: 60, weight: .bold)) // fixed art: the share poster
                        .monospacedDigit()
                    Text(poster.minutes == 1 ? "minute" : "minutes").font(Typo.subhead)
                }
                // The number lands with one heavy tap of the phone.
                .scaleEffect(drawn || reduceMotion ? 1 : 1.5)
                .opacity(drawn ? 1 : 0)
                .accessibilityElement(children: .combine)
            }
            .frame(width: 190, height: 190)
            VStack(spacing: Metrics.space1) {
                Text(poster.title).font(Typo.title)
                if let milestone = poster.milestone { Text(milestone).font(Typo.subhead) }
            }
            .multilineTextAlignment(.center)
            HStack(alignment: .top, spacing: Metrics.space2) {
                ForEach(poster.facts.indices, id: \.self) { i in
                    VStack(spacing: 2) {
                        Text(poster.facts[i].0).font(Typo.title).monospacedDigit()
                        Text(poster.facts[i].1).font(Typo.caption).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
