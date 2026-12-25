import DesignSystem
import HyroxCore
import SwiftUI

/// Warm-up, main work and cool-down, in the order you do them.
struct DayPart: Identifiable, Equatable {
    enum Role: String { case warmUp, main, coolDown }
    var role: Role
    var steps: [DayStep]
    /// Place of its first step in the session, from 1.
    var first: Int
    var minutes: Int?
    var id: String { role.rawValue }

    var title: String {
        switch role {
        case .warmUp: "Warm-up"
        case .main: "Main work"
        case .coolDown: "Cool-down"
        }
    }

    /// The steps up to the first real exercise are the warm-up, the ones
    /// after the last are the cool-down. A day of stretching is all main work.
    static func parts(_ steps: [DayStep], minutes: Int) -> [DayPart] {
        func says(_ step: DayStep, _ words: [String]) -> Bool {
            let name = step.name.lowercased()
            return words.contains(where: name.contains)
        }
        var start = 0
        while start < steps.count, says(steps[start], ["warm", "activation"]) { start += 1 }
        var end = steps.count
        while end > start, says(steps[end - 1], ["cool", "stretch"]) { end -= 1 }
        if start >= end { (start, end) = (0, steps.count) }

        func total(_ part: ArraySlice<DayStep>) -> Int? {
            let known = part.compactMap(\.seconds)
            guard !part.isEmpty, known.count == part.count else { return nil }
            return Int((Double(known.reduce(0, +)) / 60).rounded())
        }
        let warm = total(steps[..<start]), cool = total(steps[end...])
        let timed = (start == 0 || warm != nil) && (end == steps.count || cool != nil)
        let main = minutes - (warm ?? 0) - (cool ?? 0)
        return [
            DayPart(role: .warmUp, steps: Array(steps[..<start]), first: 1, minutes: warm),
            DayPart(role: .main, steps: Array(steps[start..<end]), first: start + 1, minutes: timed && main > 0 ? main : nil),
            DayPart(role: .coolDown, steps: Array(steps[end...]), first: end + 1, minutes: cool),
        ].filter { !$0.steps.isEmpty }
    }
}

/// A session from top to bottom on one line: warm-up moves as a short list,
/// main exercises with a moving figure, the cool-down as a list again. A tap
/// on anything shows how to do it, in place. The same on Today, Plan and the
/// session sheet.
struct WorkoutTimeline: View {
    let steps: [DayStep]
    let minutes: Int
    let kind: TrainingKind
    @State private var open: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            ForEach(DayPart.parts(steps, minutes: minutes)) { part in
                section(part, kind: part.role == .main ? kind : .recovery)
            }
        }
    }

    private func section(_ part: DayPart, kind: TrainingKind) -> some View {
        let color = kind.color
        return VStack(alignment: .leading, spacing: Metrics.space1) {
            HStack {
                Text(part.title).font(Typo.subheadStrong).foregroundStyle(kind.textColor)
                Spacer(minLength: Metrics.space2)
                if let minutes = part.minutes, minutes > 0 {
                    Text(counted(minutes, "minute")).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                }
            }
            .accessibilityElement(children: .combine)
            ForEach(Array(part.steps.enumerated()), id: \.element.id) { i, step in
                if step.moves.isEmpty {
                    exercise(step, number: part.first + i)
                } else {
                    // A block named like its part needs no second title.
                    routine(step, number: part.first + i, color: color, showsName: part.role == .main || part.steps.count > 1)
                }
            }
        }
        .padding(.leading, Metrics.space4)
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .top) {
                Capsule().fill(color).frame(width: 3)
                    // Starts behind the dot, so no end of the line shows above it.
                    .padding(.top, Metrics.space2)
                Circle().fill(color).frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Palette.background, lineWidth: 3).padding(-1.5))
                    .padding(.top, Metrics.space1)
            }
            .frame(width: 11)
            .accessibilityHidden(true)
        }
    }

    // MARK: Warm-up and cool-down moves

    /// The moves as one line each. The whole list is one tap target.
    private func routine(_ step: DayStep, number: Int, color: Color, showsName: Bool) -> some View {
        let isOpen = open.contains(step.id)
        return VStack(alignment: .leading, spacing: isOpen ? Metrics.space3 : Metrics.space1) {
            if showsName { Text(step.name).font(Typo.headline) }
            ForEach(step.moves) { move in
                if isOpen {
                    HStack(alignment: .top, spacing: Metrics.space3) {
                        figure(move.id, kind: .recovery, color: color)
                        VStack(alignment: .leading, spacing: Metrics.space1) {
                            line(move, strong: true)
                            HowTo(steps: move.move.steps, feel: move.move.feel, easier: move.move.easier)
                        }
                    }
                } else {
                    line(move, strong: false)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.hitTarget, alignment: .leading)
        .tappable(step.id, isOpen: isOpen, label: spoken(step, number: number, isOpen: isOpen)) { toggle(step.id) }
    }

    private func line(_ move: PrepStep, strong: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.space2) {
            Text(move.move.name).font(strong ? Typo.headline : Typo.subhead)
            Spacer(minLength: 0)
            Text(move.amount).font(Typo.subhead).monospacedDigit().foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.trailing)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Main exercises

    private func exercise(_ step: DayStep, number: Int) -> some View {
        let entry = MoveLibrary.entry(step.exerciseID)
        let isOpen = open.contains(step.id)
        let canOpen = entry != nil || step.notes != nil
        return HStack(alignment: .top, spacing: Metrics.space3) {
            figure(step.exerciseID, kind: step.kind, color: step.kind.color)
            VStack(alignment: .leading, spacing: 0) {
                Text(step.name).font(Typo.headline)
                Self.numbers(step).font(Typo.subhead).monospacedDigit()
                if let summary = entry?.summary ?? step.notes, !isOpen {
                    Text(summary).font(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(2)
                }
                if isOpen {
                    HowTo(steps: entry?.steps ?? [], feel: entry?.feel, easier: entry?.easier,
                          note: step.notes, effort: step.effort, why: entry?.why)
                        .padding(.top, Metrics.space1)
                        .transition(.opacity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: Metrics.figure, alignment: .leading)
        }
        .padding(.vertical, Metrics.space1)
        .tappable(step.id, isOpen: isOpen, enabled: canOpen, label: spoken(step, number: number, isOpen: isOpen)) { toggle(step.id) }
    }

    /// "3 × 10 reps · 10 kg · rest 60 seconds": numbers in the main text
    /// colour, the words around them quieter.
    static func numbers(_ step: DayStep) -> Text {
        func quiet(_ text: String) -> Text { Text(text).foregroundColor(Palette.textSecondary) }
        // For work with a weight or reps the effort waits behind the tap.
        let metrics = step.metrics.filter { !$0.caption.hasPrefix("effort") || step.kind == .run || step.metrics.count == 1 }
        guard !metrics.isEmpty else { return quiet(step.plainDose) }
        var line = Text(""), separator = ""
        for (i, metric) in metrics.enumerated() {
            line = line + quiet(separator) + Text(metric.value).foregroundColor(Palette.textPrimary)
            if i == 0, metrics.count > 1, ["sets", "rounds"].contains(metric.caption) {
                separator = " × "
            } else {
                let unit = metric.unit ?? metric.caption
                line = line + quiet(unit.isEmpty ? "" : " \(unit)")
                separator = " · "
            }
        }
        return step.rest.map { line + quiet(" · \($0)") } ?? line
    }

    // MARK: Parts

    @ViewBuilder
    private func figure(_ moveID: String?, kind: TrainingKind, color: Color) -> some View {
        if let figure = MoveFigure(moveID, size: Metrics.figure, color: color, ground: Palette.background) {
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

    private func spoken(_ step: DayStep, number: Int, isOpen: Bool) -> String {
        let entry = MoveLibrary.entry(step.exerciseID)
        var parts = ["Step \(number). \(step.name)"]
        parts.append(step.metrics.isEmpty ? step.plainDose : step.metrics.map { "\($0.value) \($0.caption)" }.joined(separator: ", "))
        parts.append(step.rest ?? "")
        for move in step.moves {
            parts.append("\(move.move.name), \(move.amount)")
            if isOpen { parts += move.move.steps }
        }
        if step.moves.isEmpty {
            parts.append(isOpen ? "" : entry?.summary ?? "")
            if isOpen { parts += entry?.steps ?? [] }
            parts.append(step.notes ?? "")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

private extension View {
    /// One tap target that opens in place, and one VoiceOver element.
    func tappable(_ id: String, isOpen: Bool, enabled: Bool = true, label: String, action: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture { if enabled { action() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityHint(!enabled ? "" : isOpen ? "Hides how to do it" : "Shows how to do it")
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
