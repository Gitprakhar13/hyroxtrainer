import DesignSystem
import HyroxCore
import SwiftUI

/// "Make it mine": three quick tap-tile steps (race, goal, running), then
/// the plan is built and previewed before the person accepts it.
struct IntakeFlow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var answers = IntakeAnswers()
    @State private var step = 0
    @State private var hasRace = true
    @State private var raceDate = Calendar.current.date(byAdding: .weekOfYear, value: 14, to: .now) ?? .now
    @State private var targetMinutes = 90

    private let steps = ["Your race", "Your goal", "Your running"]

    var body: some View {
        NavigationStack {
            Group {
                switch app.plans.generation {
                case .idle, .failed:
                    questions
                case .building:
                    BuildingView()
                case .ready(let draft):
                    PlanPreviewView(plan: draft, onAccept: accept, onBack: { app.plans.discardDraft() })
                }
            }
            .background(Palette.groundLight.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        app.plans.discardDraft()
                        dismiss()
                    }
                }
            }
        }
    }

    // MARK: - Questions

    private var questions: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StepDots(count: steps.count, current: step)
                    Text("Step \(step + 1) of \(steps.count)").font(Typo.micro).foregroundStyle(Palette.textSecondary)
                    Text(steps[step]).font(Typo.title)
                    switch step {
                    case 0: raceStep
                    case 1: goalStep
                    default: runningStep
                    }
                    if case .failed(let message) = app.plans.generation {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(Typo.caption).foregroundStyle(Palette.orangeDeep)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 8)
            }
            footer
        }
        .navigationBarTitleDisplayModeInlineIfAvailable()
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let problem = currentProblem {
                Text(problem).font(Typo.caption).foregroundStyle(Palette.orangeDeep)
            }
            HStack(spacing: 10) {
                if step > 0 {
                    Button("Back") { withAnimation { step -= 1 } }
                        .buttonStyle(.outline)
                        .frame(maxWidth: 120)
                }
                Button(step == steps.count - 1 ? "Build my plan" : "Next") { next() }
                    .buttonStyle(.primary)
                    .disabled(currentProblem != nil)
            }
        }
        .padding(Metrics.gutter)
        .background(Palette.groundLight)
    }

    private var currentProblem: String? {
        step == 0 ? syncedAnswers.raceDateProblem() : nil
    }

    /// Answers with the date and goal pickers folded in.
    private var syncedAnswers: IntakeAnswers {
        var a = answers
        a.raceDate = hasRace ? raceDate : nil
        if case .target = a.goal { a.goal = .target(seconds: targetMinutes * 60) }
        return a
    }

    private func next() {
        if step < steps.count - 1 {
            withAnimation { step += 1 }
        } else {
            let final = syncedAnswers
            Task { await app.plans.build(final) }
        }
    }

    private func accept() {
        Task {
            if await app.plans.acceptDraft() { dismiss() }
        }
    }

    // MARK: Step 1: race

    private var raceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            TileRow(options: [("Race booked", true), ("Not yet", false)], selection: $hasRace)
            if hasRace {
                Card {
                    DatePicker("Race day", selection: $raceDate, in: Date.now..., displayedComponents: .date)
                        .font(Typo.headline)
                }
            } else {
                Text("We'll build a 12-week block to get you race ready. Add a race any time.")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Text("Format").font(Typo.headline)
            TileRow(options: IntakeAnswers.Format.allCases.map { ($0.rawValue.capitalized, $0) }, selection: $answers.format)
            Text("Division").font(Typo.headline)
            TileRow(options: IntakeAnswers.Division.allCases.map { ($0.rawValue.capitalized, $0) }, selection: $answers.division)
            Text("Category").font(Typo.headline)
            TileRow(options: IntakeAnswers.Category.allCases.map { ($0.rawValue.capitalized, $0) }, selection: $answers.category)
        }
    }

    // MARK: Step 2: goal

    private var goalStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            BigTile(title: "Finish strong", subtitle: "First race, or just want to get round well",
                    symbol: "flag.checkered", isOn: answers.goal == .finish) {
                answers.goal = .finish
            }
            BigTile(title: "Hit a time", subtitle: "I've a finish time in mind",
                    symbol: "stopwatch.fill", isOn: answers.goal != .finish) {
                answers.goal = .target(seconds: targetMinutes * 60)
            }
            if answers.goal != .finish {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Goal time").font(Typo.micro).foregroundStyle(Palette.textSecondary)
                        Text(RaceTime.format(targetMinutes * 60)).font(.system(size: 34, weight: .black))
                        Stepper("Goal time", value: $targetMinutes, in: 50...200, step: 5).labelsHidden()
                    }
                }
            }
        }
    }

    // MARK: Step 3: running

    private var runningStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your 5 km time right now").font(Typo.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(IntakeAnswers.FiveKBand.allCases) { band in
                    Tile(title: band.label, isOn: answers.fiveK == band) { answers.fiveK = band }
                }
                Tile(title: "Not sure", isOn: answers.fiveK == nil) { answers.fiveK = nil }
            }
            Text("Training days a week").font(Typo.headline)
            TileRow(options: (3...6).map { ("\($0)", $0) }, selection: $answers.daysPerWeek)
            Text("Longest session").font(Typo.headline)
            TileRow(options: [("45 min", 45), ("60 min", 60), ("75 min", 75), ("90 min", 90)], selection: $answers.maxSessionMinutes)
            Text("Injuries, past race splits and your gym can sharpen the plan later, in Profile.")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
        }
    }
}

// MARK: - Building

private struct BuildingView: View {
    @State private var spin = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                ProgressRing(progress: 0.7, color: Palette.orange, lineWidth: 10)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(.linear(duration: 1.2).repeatForever(autoreverses: false), value: spin)
                Image(systemName: "figure.run").font(.system(size: 30, weight: .bold)).foregroundStyle(Palette.orange)
            }
            .frame(width: 96, height: 96)
            Text("Building your plan").font(Typo.title)
            Text("Setting your segment targets, phases and every session.")
                .font(Typo.body).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            Spacer()
        }
        .padding(Metrics.gutter)
        .onAppear { spin = true }
    }
}

// MARK: - Tiles

struct StepDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(i <= current ? Palette.orange : Palette.line).frame(height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

struct Tile: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(isOn ? .white : Palette.ink)
                .background(isOn ? Palette.ink : Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isOn ? .clear : Palette.line, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct TileRow<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.1) { label, value in
                Tile(title: label, isOn: selection == value) { selection = value }
            }
        }
    }
}

struct BigTile: View {
    let title: String
    let subtitle: String
    let symbol: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(isOn ? Palette.ink : Palette.orange)
                    .frame(width: 48, height: 48)
                    .background(isOn ? Palette.orange : Palette.orangeTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Typo.headline)
                    Text(subtitle).font(Typo.caption).foregroundStyle(isOn ? Palette.textOnDarkSecondary : Palette.textSecondary)
                }
                Spacer()
                if isOn { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.orange) }
            }
            .padding(16)
            .foregroundStyle(isOn ? .white : Palette.ink)
            .background(isOn ? Palette.ink : Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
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
