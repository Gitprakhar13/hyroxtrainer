import DesignSystem
import HyroxCore
import SwiftUI

/// What an exercise row says under the name: how much to do, which stands
/// out, then the rounds, weight and effort beside it.
struct RowAmount: Equatable {
    var main: String
    var more = ""

    var text: String { main + more }

    init(main: String, more: String = "") {
        self.main = main
        self.more = more
    }

    /// "10 reps each side" and ", 2 rounds".
    init(_ move: PrepStep) {
        self.init(main: move.dose, more: move.repeats.map { ", \($0)" } ?? "")
    }

    /// "8 reps" and ", 4 sets · 40 kg"; "1 minute jog, 90 seconds walk" and
    /// ", 8 rounds"; for a folded warm-up "5 minutes" and ", 5 moves".
    init(_ step: DayStep, folded: Bool = false) {
        if folded {
            let moves = counted(step.moves.count, "move")
            guard let seconds = step.seconds else { self.init(main: moves); return }
            self.init(main: StepMetric.duration(seconds), more: ", \(moves)")
            return
        }
        // For work with a weight or reps the effort waits behind the tap.
        let metrics = step.metrics.filter { !$0.isEffort || step.kind == .run || step.metrics.count == 1 }
        func words(_ m: StepMetric) -> String {
            if m.isEffort { return m.value + " effort" }
            let unit = m.unit ?? m.caption
            return unit.isEmpty ? m.value : "\(m.value) \(unit)"
        }
        // The dose leads, the sets follow it: "8 reps, 4 sets".
        let sets = metrics.first { $0.isSets }
        var rest = metrics.filter { !$0.isSets }
        guard !rest.isEmpty else {
            self.init(main: sets.map(words) ?? step.plainDose)
            return
        }
        let first = rest.removeFirst()
        var main = words(first)
        var isInterval = false
        if sets != nil, !first.isEffort, let active = step.activeRest {
            // Jog and walk intervals say both halves of a round.
            main += "\(step.name.lowercased().contains("jog") ? " jog" : step.exerciseID == "run" ? " run" : ""), \(active)"
            isInterval = true
        }
        var more = sets.map { ", \(words($0))" } ?? ""
        // Two halves and the rounds fill the line, so the effort waits too.
        for metric in rest where !(isInterval && metric.isEffort) {
            more += metric.isEffort ? ", \(words(metric).lowercased())" : " · \(words(metric))"
        }
        self.init(main: main, more: more)
    }
}

extension DayStep {
    /// Warm-up and cool-down blocks around the real exercises show as one row
    /// each, so the exercises stand out. A day of only stretching is the work
    /// itself, so there every move is shown.
    static func folded(_ steps: [DayStep]) -> Set<String> {
        guard let first = steps.firstIndex(where: { $0.moves.isEmpty }),
              let last = steps.lastIndex(where: { $0.moves.isEmpty }) else { return [] }
        return Set((steps[..<first] + steps[(last + 1)...]).map(\.id))
    }

    /// "90 seconds walk", when you keep moving between rounds.
    var activeRest: String? {
        guard let rest, let space = rest.firstIndex(of: " ") else { return nil }
        let title = rest[..<space]
        return ["walk", "jog"].contains(title) ? "\(rest[rest.index(after: space)...]) \(title)" : nil
    }

    /// "Rest 90 seconds", when you stand still between sets.
    var stillRest: String? {
        guard let rest, activeRest == nil else { return nil }
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    /// The figure beside the row. Walks and jogs the plan wrote without an
    /// exercise still get someone walking or running.
    var figureID: String? {
        guard exerciseID == nil || exerciseID == "run" else { return exerciseID }
        let words = name.lowercased().split { !$0.isLetter }
        if words.contains(where: { $0.hasPrefix("jog") || ["run", "runs", "running"].contains($0) }) { return "run" }
        return words.contains { ["walk", "walks", "walking"].contains($0) } ? "slow_walk" : exerciseID
    }

    /// "March on the spot, leg swings, ankle rocks".
    var moveNames: String {
        moves.enumerated().map { i, step in
            i == 0 ? step.move.name : step.move.name.prefix(1).lowercased() + step.move.name.dropFirst()
        }
        .joined(separator: ", ")
    }
}

private extension StepMetric {
    var isEffort: Bool { caption.hasPrefix("effort") }
    var isSets: Bool { ["sets", "rounds"].contains(caption) }
}

/// A session from top to bottom on one line. Every exercise is the same row:
/// a moving figure, its name, how much to do and one line of help. Numbers on
/// the line count the exercises; moves that belong together share a number. A
/// tap shows how to do it, in place. The same on Today, Plan and the session
/// sheet.
struct WorkoutTimeline: View {
    let steps: [DayStep]
    @State private var open: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.screenColor) private var screenColor
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let folded = DayStep.folded(steps)
        // Groups of moves need more air between them than single rows.
        let grouped = steps.contains { !folded.contains($0.id) && $0.moves.count > 1 }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                let isLast = i == steps.count - 1
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    if step.moves.isEmpty {
                        exercise(step, number: i + 1)
                    } else if folded.contains(step.id) {
                        routine(step, number: i + 1)
                    } else {
                        ForEach(Array(step.moves.enumerated()), id: \.element.id) { j, move in
                            self.move(move, in: step, number: j == 0 ? i + 1 : nil)
                        }
                    }
                }
                .padding(.bottom, isLast ? 0 : grouped ? Metrics.space5 : Metrics.space2)
                .padding(.leading, Metrics.space6 + Metrics.space3)
                .overlay(alignment: .topLeading) { marker(i + 1, isLast: isLast) }
            }
        }
    }

    /// The number, level with the figure, and the line down to the next one.
    private func marker(_ number: Int, isLast: Bool) -> some View {
        ZStack(alignment: .top) {
            if !isLast {
                Capsule().fill(Palette.separator).frame(width: 2)
                    .padding(.top, Metrics.space10)
                    .padding(.bottom, -Metrics.space2)
            }
            Text("\(number)").font(Typo.caption.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: Metrics.space6, height: Metrics.space6)
                .background(Palette.fill, in: Circle())
                .padding(.top, (Metrics.figure - Metrics.space6) / 2)
        }
        .frame(width: Metrics.space6)
        .accessibilityHidden(true)
    }

    // MARK: Rows

    /// One exercise.
    private func exercise(_ step: DayStep, number: Int) -> some View {
        let entry = MoveLibrary.entry(step.exerciseID)
        let isOpen = open.contains(step.id)
        let amount = RowAmount(step)
        // A run's own note says more than how to run.
        let help = step.kind == .run ? step.notes ?? entry?.summary : entry?.summary ?? step.notes
        let caption = [step.stillRest, isOpen ? nil : help].compactMap { $0 }.joined(separator: ". ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return row(figure: step.figureID, kind: step.kind, name: step.name, amount: amount, caption: caption) {
            if isOpen {
                HowTo(steps: entry?.steps ?? [], feel: entry?.feel, easier: entry?.easier,
                      note: step.notes, effort: step.effort, why: entry?.why)
            }
        }
        .tappable(isOpen: isOpen, enabled: entry != nil || step.notes != nil,
                  label: Self.spoken(number, step.name, amount.text, step.stillRest, isOpen ? nil : help)
                      + Self.spoken(isOpen ? (entry?.steps ?? []) + [step.notes] : [])) { toggle(step.id) }
    }

    /// One move of a warm-up, stretch or cool-down.
    private func move(_ step: PrepStep, in block: DayStep, number: Int?) -> some View {
        let id = "\(block.id) \(step.id)"
        let isOpen = open.contains(id)
        let amount = RowAmount(step)
        return row(figure: step.id, kind: .recovery, name: step.move.name, amount: amount) {
            if isOpen { HowTo(steps: step.move.steps, feel: step.move.feel, easier: step.move.easier) }
        }
        .tappable(isOpen: isOpen, label: Self.spoken(number, step.move.name, amount.text)
            + Self.spoken(isOpen ? step.move.steps : [])) { toggle(id) }
    }

    /// A whole warm-up or cool-down as one row. A tap lists its moves.
    @ViewBuilder
    private func routine(_ step: DayStep, number: Int) -> some View {
        let isOpen = open.contains(step.id)
        let amount = RowAmount(step, folded: true)
        row(figure: step.moves.first?.id, kind: .recovery, name: step.name, amount: amount,
            caption: isOpen ? "" : step.moveNames) { EmptyView() }
            .tappable(isOpen: isOpen, shows: "the moves", label: Self.spoken(number, step.name, amount.text, step.moveNames)) {
                toggle(step.id)
            }
        if isOpen {
            ForEach(step.moves) { move($0, in: step, number: nil) }
                .transition(.opacity)
        }
    }

    private func row<Detail: View>(figure id: String?, kind: TrainingKind, name: String, amount: RowAmount, caption: String = "",
                                   @ViewBuilder detail: () -> Detail) -> some View {
        HStack(alignment: .top, spacing: Metrics.space3) {
            figure(id, kind: kind)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(Typo.headline)
                if !amount.text.isEmpty {
                    (Text(amount.main).fontWeight(.semibold).foregroundColor(screenColor.amount)
                        + Text(amount.more).foregroundColor(Palette.textSecondary))
                        .font(Typo.subhead).monospacedDigit()
                }
                if !caption.isEmpty {
                    Text(caption).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        // Larger text gets the room it needs.
                        .lineLimit(typeSize > .large ? nil : 2)
                }
                detail()
                    .padding(.top, Metrics.space1)
                    .transition(.opacity)
            }
            .fixedSize(horizontal: false, vertical: true)
            // A name and amount alone sit level with the figure.
            .frame(maxWidth: .infinity, minHeight: Metrics.figure, alignment: .leading)
        }
    }

    @ViewBuilder
    private func figure(_ moveID: String?, kind: TrainingKind) -> some View {
        if let figure = MoveFigure(moveID, size: Metrics.figure, color: Palette.textPrimary, ground: Palette.background) {
            figure.clipShape(RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        } else {
            IconTile(Glyph(exerciseID: moveID) ?? kind.glyph).frame(width: Metrics.figure, height: Metrics.figure)
        }
    }

    private func toggle(_ id: String) {
        withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) {
            if open.contains(id) { open.remove(id) } else { open.insert(id) }
        }
    }

    /// "Step 2. Back squat. 8 reps, 4 sets · 40 kg."
    private static func spoken(_ number: Int?, _ parts: String?...) -> String {
        spoken([number.map { "Step \($0)" }] + parts)
    }

    private static func spoken(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.map { "\($0). " }.joined()
    }
}

private extension View {
    /// One tap target that opens in place, and one VoiceOver element.
    func tappable(isOpen: Bool, enabled: Bool = true, shows what: String = "how to do it", label: String,
                  action: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture { if enabled { action() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityHint(!enabled ? "" : "\(isOpen ? "Hides" : "Shows") \(what)")
            .accessibilityAddTraits(enabled ? .isButton : [])
            .accessibilityAction { if enabled { action() } }
    }
}

/// How to do a move: numbered steps first, then what it should feel like, an
/// easier way, and why it's there last.
struct HowTo: View {
    let steps: [String]
    var feel: String? = nil
    var easier: String? = nil
    var note: String? = nil
    var effort: String? = nil
    var why: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space1) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: Metrics.space2) {
                    Text("\(i + 1)").foregroundStyle(Palette.textSecondary).monospacedDigit()
                    Text(step)
                }
            }
            extra("You should feel", feel)
            extra("Easier", easier)
            extra("Effort", effort)
            extra("From your coach", note)
            extra("Why", why)
        }
        .font(Typo.subhead)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func extra(_ title: String, _ text: String?) -> some View {
        if let text {
            Text("\(title): ").fontWeight(.semibold) + Text(text).foregroundColor(Palette.textSecondary)
        }
    }
}

/// Why the session is in the plan: one quiet line that opens.
struct WhyLine: View {
    let text: String
    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { isOpen.toggle() }
            } label: {
                HStack(spacing: Metrics.space1) {
                    Text("Why this workout")
                    Image(systemName: "chevron.down").font(Typo.caption).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .font(Typo.subhead)
                .foregroundStyle(Palette.textSecondary)
                .frame(minHeight: Metrics.hitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                Text(text).font(Typo.subhead).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
