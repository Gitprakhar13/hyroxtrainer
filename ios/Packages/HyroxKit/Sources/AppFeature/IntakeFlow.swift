import AuthKit
import DesignSystem
import HyroxCore
import SwiftUI

/// Sign Up / "Make It Mine" (V4 setup): three quick steps, the plan is built
/// and previewed, and after Start This Plan a guest is offered to save it
/// to an Apple or Google account (or stay a guest).
struct IntakeFlow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Saved on every change, so closing the questions keeps the answers.
    @State private var draft = IntakeDraft()
    /// Opened with answers from an earlier visit.
    @State private var resumed = false
    @State private var forward = true
    @State private var askToSave = false
    @State private var askAI = false
    @State private var checkingAI = false

    private var step: Int { draft.step }

    private let titles = ["What are you training for?", "What's your goal?", "How often can you train?",
                          "About you", "Your last Hyrox"]
    private let subtitles = ["Pick your race day, or train for 12 weeks without one.",
                             "This sets your segment targets.",
                             "This sets your first paces and loads. You can change it any week.",
                             "So the plan fits your body and keeps load off anything that hurts.",
                             "Optional. Your station times show where you lose the most time, so the plan works on those."]
    private var lastStep: Int { titles.count - 1 }

    var body: some View {
        NavigationStack {
            ZStack {
                if askToSave {
                    SavePlanView { dismiss() }
                        .transition(.opacity)
                } else {
                    switch app.plans.generation {
                    case .failed(let message) where app.plans.canRetryBuild:
                        BuildFailedView(message: message,
                                        onRetry: { Task { await app.plans.retryBuild() } },
                                        onEdit: { app.plans.editAnswersAfterFailure() })
                    case .idle, .failed:
                        questions
                    case .building:
                        BuildingView(started: app.plans.buildStarted ?? .now)
                    case .ready(let draft):
                        PlanPreviewView(plan: draft, onAccept: accept, onBack: { app.plans.discardDraft() })
                    }
                }
            }
            .animation(Motion.smooth, value: askToSave)
            .foregroundStyle(Palette.textPrimary)
            // Fill the sheet so no white shows at the sides of short screens.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background.ignoresSafeArea())
            .toolbar {
                if !askToSave {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            app.plans.discardDraft()
                            dismiss()
                        }
                    }
                }
            }
            .navigationBarTitleDisplayModeInlineIfAvailable()
        }
        .tint(Palette.accent)
        .onAppear {
            guard let saved = app.plans.intakeDraft else { return }
            draft = saved
            resumed = true
        }
        .onChange(of: draft) { _, new in app.plans.keepIntake(new) }
        // Normally agreed to at sign-up. Without an answer, ask before the
        // training answers are sent: they may go to Google's AI.
        .sheet(isPresented: $askAI) { AIConsentSheet { build() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { app.plans.checkStalledBuild() }
        }
    }

    // MARK: - Questions

    private var questions: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.fill)
                        Capsule().fill(Palette.accent).frame(width: geo.size.width * Double(step + 1) / Double(titles.count))
                    }
                }
                .frame(height: 6)
                .animation(Motion.smooth, value: step)
                .accessibilityHidden(true)
                Text("Step \(step + 1) of \(titles.count)").font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, Metrics.gutter)

            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space5) {
                    VStack(alignment: .leading, spacing: Metrics.space1) {
                        if step == 0, let first = app.auth.state.user?.firstName {
                            Text("Hi, \(first)").font(Typo.subhead).foregroundStyle(Palette.accentText)
                        }
                        if resumed {
                            HStack(spacing: Metrics.space2) {
                                Text("Your answers were saved.").foregroundStyle(Palette.textSecondary)
                                Button("Start Over", action: startOver).foregroundStyle(Palette.accentText)
                            }
                            .font(Typo.subhead)
                        }
                        Text(titles[step]).font(Typo.largeTitle)
                        Text(subtitles[step]).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    }
                    Group {
                        switch step {
                        case 0: raceStep
                        case 1: goalStep
                        case 2: runningStep
                        case 3: aboutStep
                        default: lastRaceStep
                        }
                    }
                    if case .failed(let message) = app.plans.generation {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(Typo.caption).foregroundStyle(Palette.danger)
                    }
                }
                .id(step)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(x: forward ? 24 : -24).combined(with: .opacity),
                    removal: .opacity))
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.space4)
            }
            footer
        }
    }

    private var footer: some View {
        VStack(spacing: Metrics.space2) {
            if let problem = currentProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
            }
            HStack(spacing: Metrics.space3) {
                if step > 0 {
                    Button { go(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.outline)
                        .frame(width: 72)
                        .accessibilityLabel("Back")
                }
                if step == lastStep && draft.finishText.isEmpty && draft.stationText.allSatisfy(\.isEmpty) {
                    Button("Skip and Build") { next() }
                        .buttonStyle(.primary)
                } else {
                    Button(step == lastStep ? "Build My Plan" : "Continue") { next() }
                        .buttonStyle(.primary)
                        .disabled(currentProblem != nil)
                }
            }
        }
        .padding(Metrics.gutter)
        .background(Palette.background)
    }

    private var currentProblem: String? {
        switch step {
        case 0: return draft.toSend.raceDateProblem()
        case 4:
            if !draft.finishText.isEmpty && RaceTime.parse(draft.finishText) == nil { return "Enter the finish time like 1:32:10." }
            if draft.stationText.contains(where: { !$0.isEmpty && RaceTime.parse($0) == nil }) { return "Enter station times like 4:35." }
            return nil
        default: return nil
        }
    }

    private func startOver() {
        forward = false
        withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) {
            draft = IntakeDraft()
            resumed = false
        }
    }

    private func go(_ delta: Int) {
        forward = delta > 0
        withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { draft.step += delta }
    }

    private func next() {
        if step < lastStep {
            go(1)
        } else {
            Task {
                guard !checkingAI else { return }
                checkingAI = true
                defer { checkingAI = false }
                // Turned off or answered on another phone: match it first.
                await app.ai.refresh()
                if app.ai.isAllowed == nil { askAI = true } else { build() }
            }
        }
    }

    private func build() {
        let answers = draft.toSend
        Task {
            await app.plans.build(answers)
            // The server makes an under-18's profile private.
            if let age = answers.age, age < 18 { await app.profile.load() }
        }
    }

    private func accept() {
        Task {
            guard await app.plans.acceptDraft() else { return }
            if case .guest = app.auth.state {
                askToSave = true
            } else {
                dismiss()
            }
        }
    }

    // MARK: Step 1: race

    private var raceStep: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            VStack(spacing: Metrics.rowSpacing) {
                ChoiceRow(title: "I have a race booked", subtitle: "We'll count down to race day", symbol: "flag.checkered",
                          color: Palette.accent, tint: Palette.blueTint, isOn: draft.hasRace) { draft.hasRace = true }
                ChoiceRow(title: "No race booked", subtitle: "Train for 12 weeks, add a race any time", symbol: "calendar",
                          color: Palette.teal, tint: Palette.tealTint, isOn: !draft.hasRace) { draft.hasRace = false }
            }
            if draft.hasRace {
                Card {
                    DatePicker("Race day", selection: $draft.raceDate, in: Date.now..., displayedComponents: .date)
                        .font(Typo.headline)
                }
                .transition(.opacity)
            }
            // Men is picked at first, so this must show without scrolling.
            Segmented(title: "Category", options: IntakeAnswers.Category.allCases.map { ($0.rawValue.capitalized, $0) }, selection: $draft.answers.category)
            Segmented(title: "Format", options: IntakeAnswers.Format.allCases.map { ($0.rawValue.capitalized, $0) }, selection: $draft.answers.format)
        }
        .animation(Motion.smooth, value: draft.hasRace)
    }

    // MARK: Step 2: goal

    private var goalStep: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            VStack(spacing: Metrics.rowSpacing) {
                ChoiceRow(title: "Finish strong", subtitle: "First race, or just want to get round well",
                          symbol: "flag.checkered", color: Palette.strength, tint: Palette.strengthTint, isOn: draft.answers.goal == .finish) {
                    draft.answers.goal = .finish
                }
                ChoiceRow(title: "Hit a time", subtitle: "I have a finish time in mind",
                          symbol: "stopwatch.fill", color: Palette.accent, tint: Palette.blueTint, isOn: draft.answers.goal != .finish) {
                    draft.answers.goal = .target(seconds: draft.targetMinutes * 60)
                }
            }
            if draft.answers.goal != .finish {
                Card {
                    HStack {
                        VStack(alignment: .leading, spacing: Metrics.space1) {
                            Text("Goal time").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                            Text(RaceTime.format(draft.targetMinutes * 60))
                                .font(Typo.numberLarge).monospacedDigit()
                                .contentTransition(.numericText())
                                .animation(Motion.snappy, value: draft.targetMinutes)
                        }
                        Spacer()
                        Stepper("Goal time", value: $draft.targetMinutes, in: 50...200, step: 5).labelsHidden()
                    }
                }
                .transition(.opacity)
            }
            Segmented(title: "Division", options: IntakeAnswers.Division.allCases.map { ($0.rawValue.capitalized, $0) }, selection: $draft.answers.division)
        }
        .animation(Motion.smooth, value: draft.answers.goal == .finish)
    }

    // MARK: Step 3: running and time

    private var runningStep: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            Segmented(title: "Training days a week", options: (3...6).map { ("\($0) days", $0) }, selection: $draft.answers.daysPerWeek)
            Segmented(title: "Longest session", options: [("45 minutes", 45), ("60", 60), ("75", 75), ("90", 90)], selection: $draft.answers.maxSessionMinutes)
            Text("Your 5 km time right now").font(Typo.headline).padding(.top, Metrics.space1)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Metrics.space2), GridItem(.flexible(), spacing: Metrics.space2)], spacing: Metrics.space2) {
                ForEach(IntakeAnswers.FiveKBand.allCases) { band in
                    Tile(title: band.label, isOn: draft.answers.fiveK == band) { draft.answers.fiveK = band }
                }
                Tile(title: "Not sure", isOn: draft.answers.fiveK == nil) { draft.answers.fiveK = nil }
            }
        }
    }

    // MARK: Step 4: about you

    private var aboutStep: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            Segmented(title: "Hyrox experience", options: IntakeAnswers.Experience.allCases.map { ($0.label, $0) },
                      selection: $draft.answers.experience)
            Segmented(title: "Units", options: [("Feet and pounds", .us), ("Metric", .metric)],
                      selection: Binding(get: { draft.body.units }, set: { draft.body.use($0) }))
            Card {
                VStack(spacing: Metrics.space3) {
                    NumberRow(title: "Age", fields: [.init("years", $draft.answers.age, 14...90)])
                    Divider()
                    if draft.body.units == .us {
                        NumberRow(title: "Height", fields: [.init("feet", $draft.body.feet, 4...7),
                                                            .init("inches", $draft.body.inches, 0...11)])
                        Divider()
                        NumberRow(title: "Weight", fields: [.init("pounds", $draft.body.pounds, 77...440)])
                    } else {
                        NumberRow(title: "Height", fields: [.init("cm", $draft.body.centimetres, 120...230)])
                        Divider()
                        NumberRow(title: "Weight", fields: [.init("kg", $draft.body.kilograms, 35...200)])
                    }
                }
            }
            if let age = draft.answers.age, age < 18 {
                Label("Under 18, your profile starts private: you approve each follower.", systemImage: "lock.fill")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Text("Anything to go easy on?").font(Typo.headline).padding(.top, Metrics.space1)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Metrics.space2), GridItem(.flexible(), spacing: Metrics.space2), GridItem(.flexible(), spacing: Metrics.space2)], spacing: Metrics.space2) {
                ForEach(IntakeAnswers.BodyArea.allCases) { area in
                    Tile(title: area.label, isOn: draft.answers.injuries.contains(area)) {
                        if draft.answers.injuries.contains(area) { draft.answers.injuries.remove(area) } else { draft.answers.injuries.insert(area) }
                    }
                }
            }
            Toggle("A doctor asked me to keep my effort moderate", isOn: $draft.answers.keepEffortModerate)
                .font(Typo.subhead)
                .tint(Palette.accent)
            if !draft.answers.injuries.isEmpty || draft.answers.keepEffortModerate {
                Card(background: Palette.blueTint) {
                    VStack(alignment: .leading, spacing: Metrics.space2) {
                        Toggle("Use this to shape my plan", isOn: $draft.answers.useHealthInfo)
                            .font(Typo.subhead).tint(Palette.accent)
                        Text("This is health data, used only to build and adjust your plan. Turn it off and the plan won't know about it.")
                            .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.smooth, value: draft.answers.injuries.isEmpty && !draft.answers.keepEffortModerate)
    }

    // MARK: Step 5: last race

    private var lastRaceStep: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            Card {
                TimeRow(title: "Finish time", placeholder: "1:32:10", text: $draft.finishText)
            }
            Text("Station times").font(Typo.headline).padding(.top, Metrics.space1)
            Card {
                VStack(spacing: Metrics.space3) {
                    ForEach(0..<8, id: \.self) { i in
                        TimeRow(title: Stations.names[i], placeholder: "m:ss", text: $draft.stationText[i])
                        if i < 7 { Divider() }
                    }
                }
            }
            Text("Find them in your results on the Hyrox site or app. Any you know help.")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
        }
    }
}

/// "Height  [ 5 ] feet [ 11 ] inches": numbers you can type or leave blank.
private struct NumberRow: View {
    struct Field: Identifiable {
        let unit: String
        let value: Binding<Int?>
        let range: ClosedRange<Int>
        var id: String { unit }

        init(_ unit: String, _ value: Binding<Int?>, _ range: ClosedRange<Int>) {
            self.unit = unit
            self.value = value
            self.range = range
        }
    }

    let title: String
    let fields: [Field]

    var body: some View {
        HStack(spacing: Metrics.space2) {
            Text(title).font(Typo.subhead)
            Spacer()
            ForEach(fields) { field in
                NumberField(title: "\(title) in \(field.unit)", placeholder: fields.count == 1 ? "Optional" : "0", value: field.value, range: field.range)
                    .frame(width: fields.count == 1 ? 80 : 32)
                Text(field.unit).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(minHeight: 36)
    }
}

/// Keeps the number as it is typed, so nothing is lost by moving on with the
/// keyboard still open. Out of range settles on the nearest allowed number.
private struct NumberField: View {
    let title: String
    let placeholder: String
    @Binding var value: Int?
    let range: ClosedRange<Int>
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .numberPadKeyboard()
            .focused($focused)
            .accessibilityLabel(title)
            .onAppear { show(value) }
            .onChange(of: text) { _, typed in
                guard focused else { return }
                value = Int(typed).map { min(max($0, range.lowerBound), range.upperBound) }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { show(value) }
            }
            .onChange(of: value) { _, new in
                if !focused { show(new) }
            }
    }

    private func show(_ number: Int?) { text = number.map(String.init) ?? "" }
}

/// A station or finish time typed as m:ss or h:mm:ss.
private struct TimeRow: View {
    let title: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack {
            Text(title).font(Typo.subhead)
            Spacer()
            TextField(placeholder, text: $text)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 100)
                .numbersAndPunctuationKeyboard()
                .foregroundStyle(!text.isEmpty && RaceTime.parse(text) == nil ? Palette.danger : Palette.textPrimary)
        }
        .frame(minHeight: 36)
    }
}

private extension View {
    @ViewBuilder func numberPadKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }

    @ViewBuilder func numbersAndPunctuationKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numbersAndPunctuation)
        #else
        self
        #endif
    }
}

// MARK: - Building

private struct BuildingView: View {
    var started: Date = .now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    var body: some View {
        VStack(spacing: Metrics.space5) {
            Spacer()
            LogoMark()
                .frame(width: 96, height: 96)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(reduceMotion ? nil : .linear(duration: 2.4).repeatForever(autoreverses: false), value: spin)
            Text("Building your plan").font(Typo.largeTitle)
            TimelineView(.periodic(from: started, by: 5)) { context in
                Text(context.date.timeIntervalSince(started) > 25
                     ? "Your coach is still writing every session. Thanks for waiting."
                     : "Setting your targets, phases and every session. This takes about two minutes.")
                    .font(Typo.body).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
                    .animation(Motion.smooth, value: context.date.timeIntervalSince(started) > 25)
            }
            Spacer()
        }
        .padding(Metrics.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { spin = true }
    }
}

/// A build that failed or ran long: say so, and offer Try Again (which
/// keeps waiting on a slow build) or going back to the answers.
private struct BuildFailedView: View {
    let message: String
    var onRetry: () -> Void
    var onEdit: () -> Void

    var body: some View {
        VStack(spacing: Metrics.space5) {
            Spacer()
            IconTile("exclamationmark.triangle.fill", color: Palette.danger, tint: Palette.fill, size: 72)
            Text("Your plan isn't ready yet").font(Typo.largeTitle).multilineTextAlignment(.center)
            Text(message)
                .font(Typo.body).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            Spacer()
            Button { onRetry() } label: { Label("Try Again", systemImage: "arrow.clockwise") }
                .buttonStyle(.primary)
            Button("Edit Answers") { onEdit() }
                .buttonStyle(.outline)
        }
        .padding(Metrics.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Save the plan (after Sign Up)

/// "Create your account to save your plan": Apple, Google, or stay a guest.
private struct SavePlanView: View {
    @Environment(AppModel.self) private var app
    var onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: Metrics.space4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 80)) // fixed art
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Palette.green)
                    .popIn()
                Text("Your plan is set").font(Typo.largeTitle).riseIn(delay: 0.1)
                Text("Create your account to keep your plan on every device and train with friends.")
                    .font(Typo.body).foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .riseIn(delay: 0.16)
            }
            Spacer()
            AccountButtons(intent: .save, onDone: onDone).riseIn(delay: 0.22)
            Button("Not Now, Stay a Guest", action: onDone)
                .font(Typo.headline)
                .foregroundStyle(Palette.accentText)
                .frame(minHeight: 44)
                .padding(.top, Metrics.space2)
            Text("Guest plans stay on this phone until you sign in.")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
        }
        .padding(Metrics.space5)
    }
}

// MARK: - Controls

/// A selectable row card with an icon tile and a check.
struct ChoiceRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: Color
    let tint: Color
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Metrics.space3) {
                IconTile(symbol, color: color, tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Typo.headline)
                    Text(subtitle).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(Typo.title)
                    .foregroundStyle(isOn ? Palette.accent : Palette.separator)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, Metrics.space3)
            .padding(.vertical, Metrics.space3)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                .stroke(isOn ? Palette.accent : .clear, lineWidth: 2))
            .foregroundStyle(Palette.textPrimary)
        }
        .buttonStyle(.plain)
        .animation(Motion.snappy, value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// iOS-style segmented choice with a sliding white thumb.
struct Segmented<Value: Hashable>: View {
    let title: String
    let options: [(String, Value)]
    @Binding var selection: Value
    @Namespace private var thumb

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Text(title).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            HStack(spacing: 2) {
                ForEach(options, id: \.1) { label, value in
                    Button {
                        withAnimation(Motion.snappy) { selection = value }
                    } label: {
                        Text(label)
                            .font(selection == value ? Typo.subheadStrong : Typo.subhead)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(Palette.textPrimary)
                            .background {
                                if selection == value {
                                    RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous)
                                        .fill(Palette.card)
                                        .cardShadow()
                                        .matchedGeometryEffect(id: "thumb", in: thumb)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == value ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
        }
    }
}

struct Tile: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typo.subheadStrong)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(isOn ? Palette.accentText : Palette.textPrimary)
                .background(isOn ? Palette.blueTint : Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                    .stroke(isOn ? Palette.accent : Palette.fill, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .animation(Motion.snappy, value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension View {
    /// Inline titles on iOS; nothing on macOS (where the package's tests build).
    @ViewBuilder
    func navigationBarTitleDisplayModeInlineIfAvailable() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
