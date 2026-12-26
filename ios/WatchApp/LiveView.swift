import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

/// The workout: the step on now, with pause and end one swipe to the left.
struct LiveView: View {
    let live: LiveWorkout
    @State private var page: Page

    enum Page { case controls, step }

    init(live: LiveWorkout, page: Page = .step) {
        self.live = live
        _page = State(initialValue: page)
    }

    var body: some View {
        TabView(selection: $page) {
            ControlsPage(live: live) { withAnimation(Motion.smooth) { page = .step } }
                .tag(Page.controls)
            StepPage(live: live)
                .tag(Page.step)
        }
        .tabViewStyle(.page)
        .foregroundStyle(Palette.onHero)
        // Before the colour, so the dots' strip lies between the two.
        .watchClockShade(dots: true)
        // Behind both pages. A page can't colour the whole screen itself.
        .background {
            TimelineView(.periodic(from: live.clock.stepStartedAt, by: 1)) { context in
                // Reps and distance have no time to fill, so the blend is there from the start.
                RisingFill(progress: live.clock.step.seconds == nil ? 1 : live.clock.progress(at: context.date), step: live.clock.current)
            }
            .ignoresSafeArea()
        }
    }
}

extension View {
    /// watchOS always draws its clock and page dots in white. On a light theme
    /// the strips behind them are black, so they stay readable.
    func watchClockShade(dots: Bool = false) -> some View {
        overlay {
            if !ScreenColor.main.isDeep {
                GeometryReader { geo in
                    let top = geo.safeAreaInsets.top
                    // The track starts right under the clock on a 40 mm Watch;
                    // the finish page has a smaller inset and more room.
                    shade(from: .top, solid: dots ? 0.63 : 0.75, clear: dots ? 0.65 : 0.85).frame(height: top).offset(y: -top)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        // Behind the page, or it would cover the dots themselves.
        .background {
            if dots, !ScreenColor.main.isDeep {
                GeometryReader { geo in
                    let bottom = geo.safeAreaInsets.bottom
                    shade(from: .bottom, solid: 0.34, clear: 0.4).frame(height: bottom).offset(y: geo.size.height)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func shade(from edge: UnitPoint, solid: Double, clear: Double) -> some View {
        LinearGradient(stops: [.init(color: .black, location: solid), .init(color: .clear, location: clear)],
                       startPoint: edge, endPoint: edge == .top ? .bottom : .top)
            .padding(.horizontal, -Metrics.space10) // out to the screen's edge
    }
}

/// One step at a time, like the iPhone's: the track, the one number that ends
/// the step (reps, metres or time left), what to do, and one button. The blend
/// rises over a timed step. On a steady run a dot shows whether the effort is
/// right, in place of a heart rate to work out.
private struct StepPage: View {
    let live: LiveWorkout
    /// Smaller than on the iPhone, but still the one thing to read mid-run.
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 46

    private var clock: WorkoutClock { live.clock }
    private var step: WorkoutPlan.Step { clock.step }
    private var words: StepWords { clock.plan.words(at: clock.current) }

    var body: some View {
        // Ticks in time with the step, so its seconds turn over evenly.
        TimelineView(.periodic(from: clock.stepStartedAt, by: 1)) { context in
            VStack(alignment: .leading, spacing: Metrics.space1) {
                TrackLine(clock.plan.track { clock.fill(ofPart: $0, at: context.date) }, current: step.part)
                    .accessibilityHidden(true)

                HStack(spacing: Metrics.space1) {
                    if let glyph = step.isBreak ? nil : Glyph(exerciseID: step.exerciseID) { GlyphView(glyph, size: Metrics.space5) }
                    Text(step.title).font(Typo.headline).lineLimit(1).minimumScaleFactor(0.7)
                }

                Text(number(at: context.date))
                    .font(.system(size: numberSize, weight: .semibold)) // fixed art: read mid-run, at arm's length
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityLabel(step.seconds != nil ? "Time left" : step.amount != nil && !step.isBreak ? "To do" : "Time so far")
                    .accessibilityValue(number(at: context.date))

                if let effort = live.effort, let rate = live.recorder.heartRate, !clock.isPaused {
                    EffortBar(effort: effort, rate: rate, max: live.recorder.maxHeartRate)
                } else {
                    // How to do a move, when it fits on the line. Half of it helps nobody.
                    ViewThatFits(in: .horizontal) {
                        if let line, !clock.isPaused { Text(line).lineLimit(1) }
                        // On a small Watch what the number counts goes before the weight.
                        if !clock.isPaused, !step.isBreak, step.seconds == nil, let caption = step.amountCaption {
                            Text(caption).lineLimit(1)
                        }
                        Text(clock.isPaused ? "Paused" : step.tag).lineLimit(1)
                        Text(clock.isPaused ? "Paused" : step.tag).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .font(Typo.subhead)
                }

                if step.isBreak, let set = clock.lastCounted, let reps = clock.reps(of: set) {
                    RepsDone(reps: reps) { live.setReps($0, of: set) }
                }

                Spacer(minLength: 0)

                HStack(spacing: Metrics.space2) {
                    if step.kind == .rest, !step.isGetReady, !clock.isLast {
                        Button { live.addRest() } label: { Text("+30") }
                            .buttonStyle(.onHeroSecondary)
                            .frame(width: 56)
                            .accessibilityLabel("30 more seconds of rest")
                    }
                    Button { live.next() } label: { Text(words.action).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, Metrics.space2) }
                        .buttonStyle(.onHero)
                        // Double tap thumb and finger, for hands on a sled.
                        .handGestureShortcut(.primaryAction)
                }
                if !needsRoom {
                    HStack {
                        let total = WorkoutClock.text(clock.elapsed(at: context.date))
                        ViewThatFits(in: .horizontal) {
                            Text("Total \(total)").lineLimit(1)
                            Text(total).lineLimit(1)
                        }
                        .monospacedDigit()
                        .accessibilityElement()
                        .accessibilityLabel("Total \(total)")
                        Spacer(minLength: Metrics.space2)
                        if live.effort == nil, let rate = live.recorder.heartRate {
                            let word = Effort.word(heartRate: rate, max: live.recorder.maxHeartRate)
                            Label(word, systemImage: "heart.fill").fixedSize().accessibilityLabel("Heart rate says \(word)")
                        }
                    }
                    .font(Typo.caption)
                }
            }
        }
        .padding(.horizontal, Metrics.space2)
        .padding(.top, Metrics.space1)
    }

    /// The effort bar and the reps to correct take the last line's place: a
    /// small Watch can't hold both, and the total is one of the less useful things.
    private var needsRoom: Bool {
        live.effort != nil && live.recorder.heartRate != nil || step.isBreak && clock.lastCounted != nil
    }

    /// Time left, the reps or metres, or the time so far when neither ends it.
    private func number(at date: Date) -> String {
        let spent = clock.spent(at: date)
        if let seconds = step.seconds { return WorkoutClock.text(max(0, Double(seconds) - spent)) }
        if !step.isBreak, let amount = step.amount { return amount }
        return WorkoutClock.text(spent)
    }

    /// What the number counts and the dose ("reps each side · 16 kg"), or
    /// what a break leads to.
    private var line: String? {
        // A "Get ready" pause names the next move in its title.
        if step.isGetReady { return step.detail.isEmpty ? step.tag : step.detail }
        if step.isBreak, !clock.isLast { return words.title }
        guard step.seconds == nil else { return words.cue.isEmpty ? nil : words.cue }
        let line = [step.amountCaption, step.numbers].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }
}

/// The range that fits the effort, and a dot for now, with what to do about it.
private struct EffortBar: View {
    let effort: EffortGuide
    let rate: Double
    let max: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space1) {
            GeometryReader { geo in
                let band = effort.band
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.onHero.opacity(0.28))
                    Capsule().fill(Palette.onHero.opacity(0.8))
                        .frame(width: geo.size.width * (band.upperBound - band.lowerBound))
                        .offset(x: geo.size.width * band.lowerBound)
                }
                .frame(height: Metrics.space2)
                .frame(maxHeight: .infinity)
                Circle().fill(Palette.onHero)
                    .overlay(Circle().stroke(Palette.heroDeep, lineWidth: 2))
                    .frame(width: Metrics.space4, height: Metrics.space4)
                    .offset(x: (geo.size.width - Metrics.space4) * EffortGuide.place(rate / Double(Swift.max(max, 1))))
                    .animation(Motion.smooth, value: rate)
            }
            .frame(height: Metrics.space4)
            Text(effort.words(rate: rate, max: max)).font(Typo.caption).lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Effort")
        .accessibilityValue(effort.words(rate: rate, max: max))
    }
}

/// The reps of the set just done, put right with the Digital Crown.
private struct RepsDone: View {
    let reps: Int
    var onChange: (Int) -> Void
    @State private var turned = 0.0
    @FocusState private var isFocused: Bool

    var body: some View {
        Label("You did \(reps)", systemImage: "digitalcrown.arrow.clockwise")
            .font(Typo.subhead).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .focusable()
            .focused($isFocused)
            .digitalCrownRotation($turned, from: 0, through: 999, by: 1, sensitivity: .low, isHapticFeedbackEnabled: true)
            .onAppear {
                turned = Double(reps)
                isFocused = true
            }
            .onChange(of: turned) { _, new in
                let whole = Int(new.rounded())
                if whole != reps { onChange(whole) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Reps you did")
            .accessibilityValue("\(reps)")
            .accessibilityAdjustableAction { turned = max(0, turned + ($0 == .increment ? 1 : -1)) }
    }
}

/// The blend that rises behind a step as its time goes by.
private struct RisingFill: View {
    let progress: Double
    /// A new step starts from the bottom again.
    let step: Int
    private let soft: CGFloat = 80

    var body: some View {
        GeometryReader { geo in
            Palette.heroDeep
                .overlay(alignment: .bottom) {
                    // Soft at the top, so no line runs through the words.
                    ScreenColor.main.top
                        .frame(height: geo.size.height + soft)
                        .mask {
                            VStack(spacing: 0) {
                                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: soft)
                                Color.black
                            }
                        }
                        .offset(y: (geo.size.height + soft) * (1 - progress))
                        .id(step)
                }
        }
        .accessibilityHidden(true)
    }
}

extension WorkoutPlan {
    /// The session as a track: runs are thin, everything else is thick.
    func track(_ fill: (Int) -> Double) -> [TrackPart] {
        parts.indices.map { i in
            TrackPart(isRun: steps.contains { $0.part == i && $0.exerciseID == "run" }, fill: fill(i))
        }
    }
}

private struct ControlsPage: View {
    let live: LiveWorkout
    var onResume: () -> Void
    @State private var confirmEnd = false
    @AppStorage(WorkoutAudio.Setting.level) private var voice = VoiceLevel.standard

    var body: some View {
        ScrollView {
            VStack(spacing: Metrics.space2) {
                Button {
                    live.togglePause()
                    if !live.clock.isPaused { onResume() }
                } label: {
                    Label(live.clock.isPaused ? "Resume" : "Pause", systemImage: live.clock.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.onHero)
                Button {
                    live.goBack()
                    onResume()
                } label: { Label("Previous Step", systemImage: "arrow.left") }
                    .buttonStyle(.onHeroSecondary)
                    .disabled(!live.clock.canGoBack)
                    .opacity(live.clock.canGoBack ? 1 : 0.4)
                Button { voice = voice.next } label: { Text("Voice: \(voice.title)").lineLimit(1).minimumScaleFactor(0.7) }
                    .buttonStyle(.onHeroSecondary)
                    .accessibilityHint("Speaks in your headphones")
                Button { confirmEnd = true } label: { Label("End", systemImage: "xmark") }
                    .buttonStyle(.onHeroSecondary)
                if !live.recorder.isRecording {
                    Text("Not saving to Apple Health. The timer still works, and your workout still goes to your plan.")
                        .font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
                }
            }
            .padding(.horizontal, Metrics.space2)
        }
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Finish and Log It") { live.finish(completed: live.clock.isLast) }
            Button("Discard Workout", role: .destructive) { live.discard() }
            Button("Keep Going", role: .cancel) {}
        }
    }
}
