import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutActivity
import WorkoutCore

/// The live workout (V4): one step at a time on a gradient (each rep, each
/// recovery and the rests between exercises), a ring that fills over the
/// step's planned time, what's up next, Back, Pause and Next. Timed steps move on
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
                WorkoutSummary(plan: plan, minutes: minutes, results: run.clock.results, partsDone: partsDone, onClose: onClose)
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
            VStack(spacing: 0) {
                HStack {
                    Button { confirmEnd = true } label: {
                        Image(systemName: "xmark").font(Typo.headline)
                            .frame(width: 44, height: 44)
                            .background(Palette.onHeroFill, in: Circle())
                    }
                    .accessibilityLabel("End workout")
                    Spacer()
                    Text(plan.title).font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary)
                    Spacer()
                    Text(Self.clock(elapsed(at: context.date)))
                        .font(Typo.subheadStrong).monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                        .accessibilityLabel("Elapsed time")
                }

                HStack(spacing: Metrics.space1) {
                    ForEach(plan.parts.indices, id: \.self) { i in
                        PartBar(fill: fill(ofPart: i, at: context.date), isCurrent: i == step.part)
                    }
                }
                .animation(Motion.smooth, value: current)
                .padding(.top, Metrics.space4)
                .accessibilityHidden(true)

                Spacer(minLength: 12)
                BlockFace(step: step, progress: progress(of: step, at: context.date),
                          remaining: remaining(of: step, at: context.date),
                          spent: run.spent(at: context.date))
                    .sensoryFeedback(.impact(weight: .light), trigger: countdownTick(of: step, at: context.date)) { _, new in
                        new > 0
                    }
                    .id(step.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(x: 24).combined(with: .opacity),
                        removal: .opacity))
                Spacer(minLength: 12)

                HStack(spacing: Metrics.space3) {
                    Text("Up next").font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
                    Text(current + 1 < plan.steps.count ? Self.upNext(plan.steps[current + 1]) : "Finish and log")
                        .font(Typo.subheadStrong).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Metrics.space4)
                .padding(.vertical, Metrics.space3)
                .background(Palette.onHeroFill, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                .padding(.bottom, Metrics.space5)

                HStack(spacing: Metrics.space3) {
                    Button(action: goBack) {
                        Image(systemName: "arrow.left")
                            .font(Typo.title)
                            .frame(width: 64, height: 64)
                            .background(Palette.onHeroFill, in: Circle())
                    }
                    .accessibilityLabel("Previous step")
                    .disabled(!run.canGoBack)
                    .opacity(run.canGoBack ? 1 : 0.4)
                    Button(action: togglePause) {
                        Image(systemName: run.isPaused ? "play.fill" : "pause.fill")
                            .font(Typo.title)
                            .frame(width: 64, height: 64)
                            .background(Palette.onHeroFill, in: Circle())
                    }
                    .accessibilityLabel(run.isPaused ? "Resume" : "Pause")
                    Button(action: advance) {
                        HStack(spacing: Metrics.space2) {
                            Text(nextLabel(step)).lineLimit(1)
                            Image(systemName: isLast ? "checkmark" : "arrow.right").font(Typo.headline)
                        }
                        .font(Typo.headline)
                        .foregroundStyle(Palette.hero)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(Palette.onHero, in: Capsule())
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, Metrics.space2)
            .padding(.bottom, Metrics.space5)
            .background(background(for: step).ignoresSafeArea())
            .animation(Motion.smooth, value: current)
            .onChange(of: context.date) { _, now in catchUp(to: now) }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: current)
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Finish and Log It") { finish(completed: run.isLast) }
            Button("Discard Workout", role: .destructive) { onClose() }
            Button("Keep Going", role: .cancel) {}
        }
    }

    // MARK: Logic

    private var isLast: Bool { run.isLast }

    private func nextLabel(_ step: WorkoutPlan.Step) -> String {
        if isLast { return "Finish" }
        if step.kind == .changeover { return "Go" }
        if step.isBreak { return "Skip rest" }
        return step.seconds == nil ? "Done" : "Next"
    }

    /// "Walk · 1:30", "Goblet squat · 10 reps", "Breathe · 0:30".
    static func upNext(_ step: WorkoutPlan.Step) -> String {
        if step.kind == .changeover { return step.title }
        let how = step.seconds.map { clock(TimeInterval($0)) }
            ?? step.amount.map { a in step.amountCaption.map { "\(a) \($0)" } ?? a }
        return [step.title, how].compactMap { $0 }.joined(separator: " · ")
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

    /// The whole screen is the hero: electric blue while you work, the deep
    /// blue during rests.
    private func background(for step: WorkoutPlan.Step) -> Color {
        step.isBreak ? Palette.heroDeep : Palette.hero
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
                Capsule().fill(isCurrent ? Palette.onHeroFill : Palette.heroDeep)
                Capsule().fill(.white).frame(width: geo.size.width * fill)
                    .animation(Motion.tick, value: fill)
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
    let spent: TimeInterval

    /// A changeover counts up; other steps count down or show their amount.
    private var isChangeover: Bool { step.kind == .changeover }

    var body: some View {
        VStack(spacing: Metrics.space5) {
            Text(step.tag)
                .font(Typo.subhead)
                .padding(.horizontal, Metrics.space4).frame(minHeight: 30)
                .background(Palette.onHeroFill, in: Capsule())
            ZStack {
                Circle().stroke(Palette.onHeroFill, lineWidth: 14)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Motion.tick, value: progress)
                VStack(spacing: 2) {
                    HeroNumber(isChangeover ? WorkoutView.clock(spent) : remaining.map(WorkoutView.clock) ?? step.amount ?? "Go")
                    Text(isChangeover ? "so far" : remaining != nil ? "left" : step.amountCaption ?? "at your pace")
                        .font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary)
                }
                .padding(.horizontal, Metrics.space6)
            }
            .frame(width: 230, height: 230)
            .accessibilityElement(children: .combine)
            VStack(spacing: Metrics.space2) {
                Text(step.title).font(Typo.largeTitle)
                if !step.detail.isEmpty {
                    Text(step.detail).font(Typo.body).foregroundStyle(Palette.onHeroSecondary)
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
    let results: [BlockResult]
    /// How many exercises were finished. Fewer than planned when ended early.
    let partsDone: Int
    var onClose: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feel = Feel.justRight
    @State private var pain = false
    @State private var saving = false
    @State private var shown = false
    @State private var saved = 0

    var body: some View {
        VStack(spacing: 0) {
            // Swipeable hero cards: the workout, then this week and any
            // milestone. Numbers roll in as each card settles. No confetti.
            TabView {
                ForEach(cards) { card in
                    ShareCard(card: card)
                        .padding(.horizontal, Metrics.gutter)
                        .padding(.bottom, Metrics.space8)
                }
            }
            .tabViewStyleIfAvailable()
            .frame(height: 380)
            .padding(.top, Metrics.space6)

            ShareLink(item: shareImage, preview: SharePreview("My workout", image: shareImage)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.secondary)
            .padding(.top, Metrics.space2)

            Card {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    Text("How did it feel?").font(Typo.headline)
                    FeelPicker(feel: $feel)
                    Button(pain ? "Pain noted. Your check-in will suggest easing off." : "Something hurt? Tell us") {
                        pain.toggle()
                    }
                    .font(Typo.subhead)
                    .foregroundStyle(Palette.accentText)
                    .frame(minHeight: 32)
                }
            }
            .padding(.top, Metrics.space4)
            .riseIn(delay: 0.3)

            if let message = app.plans.errorMessage, saving == false, saved == 0, plan.session != nil {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
                    .padding(.top, Metrics.space2)
            }

            Spacer()

            VStack(spacing: Metrics.space1) {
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
        .padding(.horizontal, Metrics.space5)
        .padding(.bottom, Metrics.space5)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .sensoryFeedback(.success, trigger: saved)
        .sensoryFeedback(.success, trigger: shown)
        .onAppear { shown = true }
    }

    /// Ended before the last exercise: said so, and saved as part of it.
    private var isPartial: Bool { partsDone < plan.parts.count }

    /// The cards to swipe through.
    private var cards: [ShareCard.Model] {
        let onPlan = !isPartial && minutes <= plan.targetMinutes + 5
        let over = minutes > plan.targetMinutes + 5
        var out = [ShareCard.Model(
            id: "workout", chip: Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)), word: isPartial ? "PART DONE" : "DONE",
            number: "\(minutes)", unit: minutes == 1 ? "minute" : "minutes", detail: plan.title,
            stats: [(isPartial ? "\(partsDone) of \(plan.parts.count)" : "\(plan.parts.count)",
                     plan.parts.count == 1 ? "exercise" : "exercises"),
                    over ? ("+\(minutes - plan.targetMinutes)", "minutes over plan")
                         : (onPlan ? "On plan" : "\(plan.targetMinutes)", onPlan ? "\(plan.targetMinutes) minutes planned" : "minutes planned")])]
        if let week = weekLine {
            out.append(ShareCard.Model(id: "week", chip: "This week", word: week.done >= week.due ? "WEEK DONE" : "KEEP GOING",
                                       number: "\(week.done)", unit: "of \(week.due) sessions",
                                       detail: week.done >= week.due ? "Every session this week. That's how race day gets easier."
                                                                     : "\(week.due - week.done) to go this week.",
                                       stats: []))
        }
        let total = app.plans.history.count + (plan.session == nil ? 0 : 1)
        if [10, 25, 50, 75, 100, 150, 200, 250, 300].contains(total) {
            out.append(ShareCard.Model(id: "milestone", chip: "Milestone", word: "\(total) CLUB",
                                       number: "\(total)", unit: "sessions", detail: "That's a habit now.", stats: []))
        }
        return out
    }

    /// This week's sessions done (counting this one) and due, when there's a plan.
    private var weekLine: (done: Int, due: Int)? {
        guard let session = plan.session, let tree = app.plans.activePlan,
              let week = tree.weeks.first(where: { $0.sessions.contains { $0.id == session.id } }) else { return nil }
        let due = week.sessions.filter { $0.status == .planned && $0.kind != .rest && $0.scheduledOn >= week.startDate }
        let done = due.filter { app.plans.isLogged($0.id) || $0.id == session.id }.count
        return due.isEmpty ? nil : (done, due.count)
    }

    /// The workout card as a picture, for Share.
    @MainActor
    private var shareImage: Image {
        let renderer = ImageRenderer(content: ShareCard(card: cards[0], animated: false).frame(width: 360))
        renderer.scale = 3
        if let cg = renderer.cgImage { return Image(decorative: cg, scale: 3) }
        return Image(systemName: "figure.run")
    }

    private func save() {
        guard let session = plan.session else { onClose(); return }
        saving = true
        let request = CreateLogRequest(sessionId: session.id, status: isPartial ? .partial : .completed, durationMinutes: minutes,
                                       rpe: feel.effort, painFlag: pain, notes: "", blockResults: results)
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

/// One swipeable finish card (design system: the step-counter share card):
/// an outlined word behind, a chip, one huge rolling number, its unit, a line,
/// and up to two small stats.
struct ShareCard: View {
    struct Model: Identifiable {
        var id: String
        var chip: String
        var word: String
        var number: String
        var unit: String
        var detail: String
        var stats: [(String, String)]
    }

    let card: Model
    var animated = true
    @State private var settled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HeroCard(padding: Metrics.space6) {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                HeroChip(card.chip)
                Text(card.word)
                    .font(.system(size: 64, weight: .bold)) // fixed art: texture, not information
                    .foregroundStyle(Palette.onHero.opacity(0.14))
                    .lineLimit(2).minimumScaleFactor(0.5)
                    .offset(y: settled || !animated || reduceMotion ? 0 : 12)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if animated { HeroNumber(card.number) } else {
                    Text(card.number).font(.system(size: 48, weight: .semibold)).monospacedDigit() // fixed art: share image
                }
                Text(card.unit).font(Typo.body)
                Text(card.detail).font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !card.stats.isEmpty {
                    HStack(spacing: Metrics.space6) {
                        ForEach(card.stats.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(card.stats[i].0).font(Typo.title).monospacedDigit()
                                Text(card.stats[i].1).font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
                            }
                        }
                    }
                    .padding(.top, Metrics.space1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
        }
        .onAppear { withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { settled = true } }
    }
}

extension View {
    /// Paged, with dots, where the platform has it.
    @ViewBuilder
    func tabViewStyleIfAvailable() -> some View {
        #if os(iOS)
        tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
        #else
        self
        #endif
    }
}
