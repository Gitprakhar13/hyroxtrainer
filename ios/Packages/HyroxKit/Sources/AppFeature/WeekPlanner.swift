import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

/// One day in the week strip and its card.
struct DayPlan: Identifiable, Equatable {
    var id: String
    /// One letter (M, T, W).
    var letter: String
    /// Spoken short name (Mon).
    var name: String
    /// Card heading ("Wednesday, 3 Dec").
    var heading: String
    var sessions: [DaySession]
    var isToday: Bool
    var isPast: Bool
    var motivation: String

    var kind: TrainingKind { sessions.first?.kind ?? .rest }
    var done: Bool { !sessions.isEmpty && sessions.allSatisfy(\.isDone) }
    var title: String { sessions.first?.title ?? "Rest" }
}

struct DaySession: Identifiable, Equatable {
    var id: String
    var title: String
    var kind: TrainingKind
    var minutes: Int
    var chips: [String]
    var rationale: String?
    /// Done, skipped or waiting to sync; nil while still to do.
    var status: String?
    /// Any workout can be started, whichever day it's planned for and even
    /// when it was skipped or done before.
    var canStart: Bool
    var canLog: Bool
    /// Every exercise in order, shown in full on the day card.
    var steps: [DayStep] = []
    var isKey = false
    /// Not done or skipped, so it can be moved or skipped.
    var canEdit = false
    /// You have a training partner to invite.
    var canInvite = false

    var isSkipped: Bool { status?.hasPrefix("Skipped") ?? false }

    /// Ended early or logged as part of it: counted, but not ticked off.
    var isPartial: Bool { status?.hasPrefix(LogStatus.partial.label) ?? false }
    var isDone: Bool { status != nil && !isSkipped && !isPartial }
    var startTitle: String { StartWorkoutButton.title(isDone: isDone) }

    /// "50 minutes · 5 exercises", "30 minutes · done", "Skipped".
    var summary: String {
        if isSkipped { return "Skipped" }
        var parts = minutes > 0 ? [counted(minutes, "minute")] : []
        if let status {
            // What was logged already has its own minutes.
            guard status == "Done" else { return status }
            parts.append("done")
        } else if !steps.isEmpty {
            parts.append(steps.count == 1 ? "1 exercise" : "\(steps.count) exercises")
        }
        return parts.joined(separator: " · ")
    }
}

/// One exercise of a session, with everything its row shows: its figure, its
/// numbers, its rest and how to do it, so nothing needs another screen.
struct DayStep: Identifiable, Equatable {
    var id: String
    var name: String
    var amount: String
    var target: String?
    /// The coach's own note, without the rest it mentions.
    var notes: String?
    var exerciseID: String? = nil
    var kind: TrainingKind = .strength
    var metrics: [StepMetric] = []
    /// "rest 60 seconds", "walk 90 seconds".
    var rest: String? = nil
    /// The real moves inside a warm-up, cool-down or stretching block.
    var moves: [PrepStep] = []
    /// How long the block takes, when the plan says so.
    var seconds: Int? = nil

    /// A session's blocks in plan order.
    static func steps(for session: PlannedSession) -> [DayStep] { steps(session.blocks, kind: session.kind) }

    static func steps(_ blocks: [PlanBlock], kind: TrainingKind) -> [DayStep] {
        let blocks = blocks.sorted { $0.position < $1.position }
        return blocks.enumerated().map { i, b in
            let hasDose = b.reps != nil || b.distanceM != nil || b.durationS != nil
            return DayStep(id: b.id.uuidString, name: b.label, amount: hasDose ? SessionSheetModel.amount(b) : "",
                           target: SessionSheetModel.target(b), notes: WorkoutPlan.note(for: b),
                           exerciseID: b.exerciseId,
                           kind: SessionSheetModel.kind(of: b.exerciseId, in: kind),
                           metrics: StepMetric.metrics(for: b),
                           rest: WorkoutPlan.rest(for: b).map { "\($0.title.lowercased()) \(StepMetric.duration($0.seconds))" },
                           moves: PrepRoutine.steps(for: i, of: blocks),
                           seconds: b.durationS.map { $0 * (b.sets ?? 1) })
        }
    }

    /// "Hard, effort 7 of 10": the row only has room for the word.
    var effort: String? {
        metrics.last { $0.caption.hasPrefix("effort") }.map { "\($0.value), \($0.caption)" }
    }

    /// The written dose when the block has no numbers.
    var plainDose: String {
        [amount, target ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One number on an exercise row and the plain word that follows it
/// ("3" / "sets", "16 kg" / "weight").
struct StepMetric: Equatable {
    var value: String
    var caption: String
    /// The unit on an exercise row, when a shorter one says the same
    /// ("40 kg", not "40 kg weight").
    var unit: String? = nil

    static func metrics(for b: PlanBlock) -> [StepMetric] {
        var out: [StepMetric] = []
        let entry = MoveLibrary.entry(b.exerciseId)
        let sets = b.sets.flatMap { $0 > 1 ? $0 : nil }
        if let sets { out.append(StepMetric(value: "\(sets)", caption: b.reps != nil ? "sets" : "rounds")) }
        if let reps = b.reps {
            out.append(StepMetric(value: "\(reps)", caption: (reps == 1 ? "rep" : "reps") + (entry?.eachSide == true ? " each side" : "")))
        }
        if let m = b.distanceM {
            out.append(StepMetric(value: WorkoutPlan.distance(m), caption: sets != nil ? "each round" : "distance", unit: ""))
        }
        if let s = b.durationS {
            let d = durationParts(s)
            out.append(StepMetric(value: d.value, caption: sets != nil ? "\(d.unit) each round" : d.unit, unit: d.unit))
        }
        if let kg = b.loadKg, kg > 0 {
            out.append(StepMetric(value: "\(kg.formatted(.number.precision(.fractionLength(0...1)))) kg",
                                  caption: entry?.weightEachHand == true ? "each hand" : "weight",
                                  unit: entry?.weightEachHand == true ? "each hand" : ""))
        }
        if let pace = b.targetPaceSKm {
            out.append(StepMetric(value: Pace.format(pace), caption: "per km"))
        } else if let level = b.targetRpe {
            out.append(StepMetric(value: Effort.word(level), caption: Effort.short(level), unit: ""))
        }
        return out
    }

    /// "45 seconds", "1 minute", "90 seconds", "5 minutes", "1 minute 30 seconds".
    /// Plain words, no short forms.
    static func duration(_ s: Int) -> String {
        let d = durationParts(s)
        return "\(d.value) \(d.unit)"
    }

    /// A number and its unit: (45, seconds), (5, minutes), (2:30, minutes).
    static func durationParts(_ s: Int) -> (value: String, unit: String) {
        if s < 60 || (s < 120 && s % 60 != 0) { return ("\(s)", s == 1 ? "second" : "seconds") }
        if s % 60 == 0 { return ("\(s / 60)", s == 60 ? "minute" : "minutes") }
        return (String(format: "%d:%02d", s / 60, s % 60), "minutes")
    }
}

/// Move, Skip and Invite for a session, behind one "…" button.
struct SessionMenu: View {
    var canInvite = false
    var onAction: (SessionSheet.Mode) -> Void

    var body: some View {
        Menu {
            Button { onAction(.move) } label: { Label("Move", systemImage: "calendar") }
            Button { onAction(.skip) } label: { Label("Skip", systemImage: "forward.fill") }
            if canInvite {
                Button { onAction(.invite) } label: { Label("Invite a Friend", systemImage: "person.2.fill") }
            }
        } label: {
            HeaderIcon("ellipsis")
        }
        .accessibilityLabel("More options")
    }
}

/// Start Workout: pale, so the workout above it stays the loudest thing on
/// the screen, and always in the same place.
struct StartWorkoutButton: View {
    var title = "Start Workout"
    var action: () -> Void
    @State private var taps = 0

    static func title(isDone: Bool) -> String { isDone ? "Do It Again" : "Start Workout" }

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Label(title, systemImage: "play.fill")
        }
        .buttonStyle(.secondary)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

/// Start Workout, pinned above the tab bar.
struct PinnedStart: View {
    var action: () -> Void

    var body: some View {
        StartWorkoutButton(action: action)
            .background(Palette.background, in: Capsule())
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.space2)
            .background(Palette.background)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

/// Today's week as seven tiles, and the chosen day's workout under them as
/// one timeline on the page, not in boxes.
struct WeekPlanner: View {
    let days: [DayPlan]
    var onStart: (String) -> Void
    var onLog: ((String) -> Void)? = nil
    /// Move, Skip or Invite for a session.
    var onAction: ((String, SessionSheet.Mode) -> Void)? = nil
    var onPutBack: ((String) -> Void)? = nil
    /// The chosen day's workout still to do, for the pinned Start Workout.
    @Binding var toStart: String?
    @State private var selection: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: DayPlan? {
        days.first { $0.id == selection } ?? days.first(where: \.isToday) ?? days.first
    }

    private var next: String? { selected?.sessions.first { $0.status == nil && $0.canStart }?.id }

    var body: some View {
        VStack(spacing: Metrics.space3) {
            strip
            if let day = selected {
                DayTimeline(day: day, pinned: next, onStart: onStart, onLog: onLog, onAction: onAction, onPutBack: onPutBack)
                    .id(day.id)
                    .transition(.opacity)
            }
        }
        .onChange(of: next, initial: true) { toStart = next }
    }

    // MARK: Strip

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                dayTile(day, index: i)
            }
        }
    }

    private func dayTile(_ day: DayPlan, index i: Int) -> some View {
        let isSelected = day.id == selected?.id
        return Button {
            withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { selection = day.id }
        } label: {
            VStack(spacing: Metrics.space2) {
                Text(day.letter).font(Typo.caption)
                    .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)
                // A finished day is a green tile with a check, so the week
                // reads like a progress bar.
                KindBadge(day.kind, done: day.done)
                    .overlay(RoundedRectangle(cornerRadius: Metrics.tileRadius + 2, style: .continuous)
                        .stroke(isSelected ? Palette.accent : day.isToday ? Palette.accent.opacity(0.35) : .clear,
                                lineWidth: 2)
                        .padding(-3))
                    .scaleEffect(isSelected ? 1.06 : 1)
                    .popIn(delay: Double(i) * Motion.stagger)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.name), \(day.title)\(day.done ? ", done" : "")\(day.isToday ? ", today" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One day: when and how long, the title, and the workout from the first
/// warm-up move to the last stretch.
private struct DayTimeline: View {
    let day: DayPlan
    /// The session the pinned Start Workout starts.
    let pinned: String?
    var onStart: (String) -> Void
    var onLog: ((String) -> Void)?
    var onAction: ((String, SessionSheet.Mode) -> Void)?
    var onPutBack: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            if day.done { done }
            if day.sessions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(heading).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    Text("Rest day").font(Typo.largeTitle)
                }
                HStack(spacing: Metrics.space3) {
                    KindBadge(.rest)
                    Text(day.motivation).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(day.sessions) { session in
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    header(session)
                    if let status = session.status { DoneBanner(status: status) }
                    if session.canStart, session.id != pinned {
                        StartWorkoutButton(title: session.startTitle) { onStart(session.id) }
                    }
                    SessionDetails(session: session, onLog: onLog, onPutBack: onPutBack)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: String { day.isToday ? "Today" : day.heading }

    private func header(_ session: DaySession) -> some View {
        HStack(spacing: Metrics.space2) {
            VStack(alignment: .leading, spacing: 0) {
                Text(session.minutes > 0 ? "\(heading) · \(counted(session.minutes, "minute"))" : heading)
                    .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                Text(session.title).font(Typo.largeTitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if session.canEdit, let onAction {
                SessionMenu(canInvite: session.canInvite) { onAction(session.id, $0) }
            }
        }
    }

    /// One place says the day is done, on solid green with a check.
    private var done: some View {
        Label {
            Text(day.motivation).font(Typo.headline)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "checkmark.circle.fill").font(Typo.title)
        }
        .foregroundStyle(Palette.onAccent)
        .padding(Metrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.success, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .accessibilityLabel("Done. \(day.motivation)")
    }
}

/// A session's title row: kind icon, title and "Run · 30 min · 3 exercises".
struct SessionHeader: View {
    let title: String
    let kind: TrainingKind
    let minutes: Int
    var exercises = 0
    var menu: SessionMenu? = nil

    var body: some View {
        HStack(spacing: Metrics.space3) {
            words
            menu
        }
    }

    private var words: some View {
        HStack(spacing: Metrics.space3) {
            KindBadge(kind, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.title)
                    .fixedSize(horizontal: false, vertical: true)
                Text(meta).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var meta: String {
        var parts = [kind.label]
        if minutes > 0 { parts.append(counted(minutes, "minute")) }
        if exercises > 1 { parts.append("\(exercises) exercises") }
        return parts.joined(separator: " · ")
    }
}

/// What was logged, right under the session title: "Done · 30 min ·
/// effort 4 of 10" on a light green line (grey when skipped). The day's
/// green banner above does the celebrating.
struct DoneBanner: View {
    let status: String

    private var skipped: Bool { status.hasPrefix("Skipped") }
    private var partial: Bool { status.hasPrefix(LogStatus.partial.label) }

    var body: some View {
        Label(status, systemImage: skipped ? "forward.fill" : partial ? "circle.lefthalf.filled" : "checkmark.circle.fill")
            .font(Typo.subhead)
            .foregroundStyle(skipped || partial ? Palette.textSecondary : Palette.greenText)
            .padding(.horizontal, Metrics.space3).frame(minHeight: 36)
            .background(skipped || partial ? Palette.fill : Palette.greenTint, in: Capsule())
    }
}
