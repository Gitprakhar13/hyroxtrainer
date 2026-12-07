import DesignSystem
import HyroxCore
import SwiftUI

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
    var done: Bool { !sessions.isEmpty && sessions.allSatisfy { $0.status != nil && $0.status != "Skipped" } }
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
    var canStart: Bool
    var canLog: Bool
    /// Every exercise in order, shown in full on the day card.
    var steps: [DayStep] = []
    /// Still ahead and not done, so it can be moved or skipped.
    var canEdit = false
    /// You have a training partner to invite.
    var canInvite = false
}

/// One exercise on the day card: "Jog", "8 rounds of 1 min",
/// "Easy effort (4 of 10)", "Walk 90 sec after each jog", with its figure,
/// big coloured numbers and how to do it, so nothing needs another screen.
struct DayStep: Identifiable, Equatable {
    var id: String
    var name: String
    var amount: String
    var target: String?
    var notes: String?
    var exerciseID: String? = nil
    var kind: TrainingKind = .strength
    var metrics: [StepMetric] = []

    /// A session's blocks in plan order, with the same reps, paces and
    /// rest the session sheet shows.
    static func steps(for session: PlannedSession) -> [DayStep] {
        session.blocks.sorted { $0.position < $1.position }.map { b in
            let hasDose = b.reps != nil || b.distanceM != nil || b.durationS != nil
            return DayStep(id: b.id.uuidString, name: b.label, amount: hasDose ? SessionSheetModel.amount(b) : "",
                           target: SessionSheetModel.target(b),
                           notes: PlainWords.clean(b.notes.flatMap { $0.isEmpty ? nil : $0 }),
                           exerciseID: b.exerciseId,
                           kind: SessionSheetModel.kind(of: b.exerciseId, in: session),
                           metrics: StepMetric.metrics(for: b))
        }
    }

    /// The written dose when the block has no numbers to show big.
    var plainDose: String {
        [amount, target ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One number on an exercise row, Activity-style: a big coloured value with
/// a plain-word caption under it ("3" / "sets", "16 kg" / "weight").
struct StepMetric: Equatable {
    enum Tone: Equatable { case count, amount, time, load, pace, effort(Int) }
    var value: String
    var caption: String
    var tone: Tone

    var color: Color {
        switch tone {
        case .count: Palette.accent
        case .amount, .time: Palette.teal
        case .load: Palette.green
        case .pace: Palette.recovery
        case .effort(let level):
            switch level {
            case ...4: Palette.green
            case 5...6: Palette.teal
            case 7...8: Palette.accent
            default: Palette.sim
            }
        }
    }

    static func metrics(for b: PlanBlock) -> [StepMetric] {
        var out: [StepMetric] = []
        let sets = b.sets.flatMap { $0 > 1 ? $0 : nil }
        if let sets { out.append(StepMetric(value: "\(sets)", caption: b.reps != nil ? "sets" : "rounds", tone: .count)) }
        if let reps = b.reps {
            out.append(StepMetric(value: "\(reps)", caption: reps == 1 ? "rep" : "reps", tone: .amount))
        }
        if let m = b.distanceM {
            out.append(StepMetric(value: WorkoutPlan.distance(m), caption: sets != nil ? "each round" : "distance", tone: .amount))
        }
        if let s = b.durationS {
            out.append(StepMetric(value: duration(s), caption: sets != nil ? "each round" : "time", tone: .time))
        }
        if let kg = b.loadKg, kg > 0 {
            out.append(StepMetric(value: "\(kg.formatted(.number.precision(.fractionLength(0...1)))) kg", caption: "weight", tone: .load))
        }
        if let pace = b.targetPaceSKm {
            out.append(StepMetric(value: Pace.format(pace), caption: "min per km", tone: .pace))
        } else if let level = b.targetRpe {
            out.append(StepMetric(value: Effort.word(level), caption: Effort.short(level), tone: .effort(level)))
        }
        return out
    }

    /// "45 sec", "1 min", "90 sec", "5 min", "1 min 30 sec" for longer odd times.
    static func duration(_ s: Int) -> String {
        if s < 60 || (s < 120 && s % 60 != 0) { return "\(s) sec" }
        if s % 60 == 0 { return "\(s / 60) min" }
        return "\(s / 60) min \(s % 60) sec"
    }
}

/// A session's exercises as rows: figure, name, big numbers, notes, and a
/// tap to open how to do it right on the card.
struct SessionSteps: View {
    let steps: [DayStep]
    @State private var openHowTo: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                row(step, number: i + 1)
            }
        }
    }

    private func row(_ step: DayStep, number: Int) -> some View {
        let entry = MoveLibrary.entry(step.exerciseID)
        let isOpen = openHowTo.contains(step.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                figure(step)
                    .overlay(alignment: .topLeading) {
                        Text("\(number)")
                            .font(.system(.caption2, weight: .heavy)).monospacedDigit()
                            .foregroundStyle(Palette.onAccent)
                            .frame(width: 20, height: 20)
                            .background(Palette.accent, in: Circle())
                            .offset(x: -6, y: -6)
                            .accessibilityHidden(true)
                    }
                VStack(alignment: .leading, spacing: 6) {
                    Text(step.name).font(.system(.headline, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if step.metrics.isEmpty {
                        if !step.plainDose.isEmpty {
                            Text(step.plainDose).font(.system(.subheadline, weight: .semibold))
                                .foregroundStyle(Palette.accentText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        FlowLayout(spacing: 14) {
                            ForEach(Array(step.metrics.enumerated()), id: \.offset) { _, metric in
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(metric.value)
                                        .font(.system(.title3, design: .rounded, weight: .heavy)).monospacedDigit()
                                        .foregroundStyle(metric.color)
                                    Text(metric.caption)
                                        .font(.system(.caption, weight: .semibold))
                                        .foregroundStyle(Palette.textSecondary)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if entry != nil {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Palette.textSecondary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                }
            }
            if let notes = step.notes {
                Label(notes, systemImage: "info.circle.fill")
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(Palette.textPrimary)
                    .labelStyle(CueLabelStyle(color: Palette.accent))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let entry {
                if isOpen {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.about).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(entry.cues, id: \.self) { cue in
                            Label(cue, systemImage: "checkmark.circle.fill")
                                .font(.system(.subheadline, weight: .semibold))
                                .labelStyle(CueLabelStyle(color: Palette.green))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    Text("How to do it")
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(Palette.accentText)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            guard entry != nil else { return }
            withAnimation(reduceMotion ? Motion.reduced : Motion.pop) {
                if isOpen { openHowTo.remove(step.id) } else { openHowTo.insert(step.id) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spoken(step, number: number))
        .accessibilityHint(entry == nil ? "" : isOpen ? "Hides how to do it" : "Shows how to do it")
        .accessibilityAddTraits(entry == nil ? [] : .isButton)
    }

    @ViewBuilder
    private func figure(_ step: DayStep) -> some View {
        let size: CGFloat = 56
        Group {
            if let move = MoveFigure.Move(exerciseID: step.exerciseID) {
                MoveFigure(move, size: size)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Image(systemName: MoveCard(id: step.id, name: step.name, amount: step.amount,
                                           exerciseID: step.exerciseID, kind: step.kind).symbol)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(step.kind.color)
                    .frame(width: size, height: size)
                    .background(step.kind.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
    }

    static func spoken(_ step: DayStep, number: Int) -> String {
        let dose = step.metrics.isEmpty ? step.plainDose : step.metrics.map { "\($0.value) \($0.caption)" }.joined(separator: ", ")
        return ["Step \(number). \(step.name)", dose, step.notes ?? ""].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// Move, Skip and With a Friend under a session, where the "…" used to be.
struct SessionActions: View {
    var canInvite = false
    var onAction: (SessionSheet.Mode) -> Void

    var body: some View {
        HStack(spacing: 8) {
            chip("Move", "calendar", fg: Palette.accentText, bg: Palette.blueTint) { onAction(.move) }
            chip("Skip", "forward.fill", fg: Palette.textPrimary, bg: Palette.fill) { onAction(.skip) }
            if canInvite {
                chip("With a Friend", "figure.2.arms.open", fg: Palette.tealText, bg: Palette.tealTint) { onAction(.invite) }
                    .accessibilityHint("Invite a training partner to this session")
            }
        }
    }

    private func chip(_ title: String, _ symbol: String, fg: Color, bg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(.subheadline, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(fg)
                .background(bg, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The big Start Workout button: the brand gradient, so it's the first thing
/// you see on the card.
struct StartWorkoutButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Start Workout", systemImage: "play.fill")
                .font(.system(.title3, weight: .heavy))
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(.white)
                .background(Palette.brandGradient, in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

/// Today's week as seven tiles. Tapping a day opens a card under the strip
/// that grows out of that day like a drop, with the day's session and a
/// line of encouragement (V4 feedback item 5).
struct WeekPlanner: View {
    let days: [DayPlan]
    var onStart: (String) -> Void
    var onLog: ((String) -> Void)? = nil
    /// Move, Skip or With a Friend for a session.
    var onAction: ((String, SessionSheet.Mode) -> Void)? = nil
    @State private var selection: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: DayPlan? {
        days.first { $0.id == selection } ?? days.first(where: \.isToday) ?? days.first
    }

    private var selectedIndex: Int { days.firstIndex { $0.id == selected?.id } ?? 0 }

    /// Where the drop's tip sits, as a fraction of the card's width.
    private func tipX(width: CGFloat) -> CGFloat {
        let inner = width - 24
        return 12 + inner * (CGFloat(selectedIndex) + 0.5) / CGFloat(max(days.count, 1))
    }

    var body: some View {
        VStack(spacing: 14) {
            strip
            if let day = selected {
                dayCard(day)
                    .id(day.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .scale(scale: 0.9, anchor: UnitPoint(x: (CGFloat(selectedIndex) + 0.5) / 7, y: 0))
                            .combined(with: .opacity),
                        removal: .opacity))
            }
        }
    }

    // MARK: Strip

    private var strip: some View {
        Card(padding: 12) {
            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                        dayTile(day, index: i)
                    }
                }
                WeekProgressBar(done: days.filter(\.done).count, due: days.filter { !$0.sessions.isEmpty }.count)
            }
        }
    }

    private func dayTile(_ day: DayPlan, index i: Int) -> some View {
        let isSelected = day.id == selected?.id
        return Button {
            withAnimation(reduceMotion ? Motion.reduced : Motion.pop) { selection = day.id }
        } label: {
            VStack(spacing: 6) {
                Text(day.letter).font(.system(.caption, weight: .bold))
                    .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)
                Image(systemName: day.done ? "checkmark" : day.kind.symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(day.done ? .white : day.kind.color)
                    .frame(width: 36, height: 36)
                    .background {
                        // A finished day glows and sparkles, so the week reads
                        // like a progress bar that celebrates.
                        if day.done {
                            ZStack {
                                Celebrate.gradient
                                SparkleField(count: 3, seed: index(of: day), maxSize: 7)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: Palette.green.opacity(0.35), radius: 6, y: 2)
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(day.kind.tint)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Palette.accent : day.isToday ? Palette.accent.opacity(0.35) : .clear,
                                lineWidth: isSelected ? 2.5 : 1.5))
                    .scaleEffect(isSelected ? 1.08 : 1)
                    .popIn(delay: 0.52 + Double(i) * 0.04)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.name), \(day.title)\(day.done ? ", done" : "")\(day.isToday ? ", today" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func index(of day: DayPlan) -> Int { days.firstIndex { $0.id == day.id } ?? 0 }

    // MARK: Day card

    private func dayCard(_ day: DayPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(day.isToday ? "Today · \(day.heading)" : day.heading)
                    .font(.system(.footnote, weight: .bold))
                    .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)
                Spacer()
                if day.done {
                    Label("Done", systemImage: "checkmark.seal.fill")
                        .font(.system(.footnote, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(minHeight: 26)
                        .background(Celebrate.gradient, in: Capsule())
                }
            }

            Label {
                Text(day.motivation).font(.system(.subheadline, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "sparkles").foregroundStyle(Palette.accent)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if day.sessions.isEmpty {
                HStack(spacing: 12) {
                    IconTile(TrainingKind.rest.symbol, color: TrainingKind.rest.color, tint: TrainingKind.rest.tint)
                    Text("Rest day").font(Typo.headline)
                }
            }
            ForEach(day.sessions) { session in
                sessionView(session)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay {
            // Today's card wears a thin brand ring, so it reads as the one to do.
            if day.isToday {
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(Palette.cardGradient, lineWidth: 2)
            }
        }
        .overlay(alignment: .topLeading) {
            GeometryReader { geo in
                Droplet()
                    .fill(Palette.card)
                    .frame(width: 28, height: 14)
                    .offset(x: tipX(width: geo.size.width) - 14, y: -13)
                    .animation(reduceMotion ? nil : Motion.pop, value: selectedIndex)
            }
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func sessionView(_ session: DaySession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SessionHeader(title: session.title, kind: session.kind, minutes: session.minutes,
                          exercises: session.steps.count)
            if let status = session.status {
                DoneBanner(status: status)
            }
            if session.status == nil && session.canStart {
                StartWorkoutButton { onStart(session.id) }
            }
            if !session.steps.isEmpty {
                SessionSteps(steps: session.steps)
            } else if !session.chips.isEmpty {
                FlowChips(chips: session.chips.map { PlainWords.clean($0) })
            }
            if let why = session.rationale {
                Label(PlainWords.clean(why), systemImage: "lightbulb.fill")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if session.status == nil && session.canLog, let onLog {
                Button { onLog(session.id) } label: {
                    Text(session.canStart ? "Already Done? Log It" : "Did It? Log It")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Palette.accentText)
            }
            if session.canEdit, let onAction {
                SessionActions(canInvite: session.canInvite) { onAction(session.id, $0) }
            }
        }
    }
}

/// A session's title row: kind icon, title and "Run · 30 min · 3 exercises".
struct SessionHeader: View {
    let title: String
    let kind: TrainingKind
    let minutes: Int
    var exercises = 0

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: kind.symbol)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(kind.color)
                .frame(width: 44, height: 44)
                .background(kind.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.title3, weight: .heavy))
                    .fixedSize(horizontal: false, vertical: true)
                Text(meta).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var meta: String {
        var parts = [kind.label]
        if minutes > 0 { parts.append("\(minutes) min") }
        if exercises > 1 { parts.append("\(exercises) exercises") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Celebrating done work

enum Celebrate {
    /// Green into teal: finished work.
    static let gradient = LinearGradient(colors: [Palette.green, Palette.teal],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Twinkling sparkles scattered over a background. Still with Reduce Motion.
struct SparkleField: View {
    var count = 5
    var seed = 0
    var maxSize: CGFloat = 10
    var color: Color = .white
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                ZStack {
                    ForEach(0..<count, id: \.self) { i in
                        let r = Self.spot(i, seed: seed)
                        let twinkle = 0.5 + 0.5 * sin(t * (1.6 + r.speed) + r.phase)
                        Image(systemName: "sparkle")
                            .font(.system(size: maxSize * (0.55 + 0.45 * r.size), weight: .bold))
                            .foregroundStyle(color)
                            .opacity(reduceMotion ? 0.7 : 0.25 + 0.75 * twinkle)
                            .scaleEffect(reduceMotion ? 1 : 0.7 + 0.4 * twinkle)
                            .position(x: geo.size.width * r.x, y: geo.size.height * r.y)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A fixed, spread-out spot per sparkle, so they don't jump between frames.
    static func spot(_ i: Int, seed: Int) -> (x: CGFloat, y: CGFloat, size: CGFloat, phase: Double, speed: Double) {
        func f(_ k: Int) -> Double {
            let v = sin(Double(i * 7919 + seed * 104_729 + k * 1_299_709)) * 43_758.5453
            return v - v.rounded(.down)
        }
        return (0.12 + 0.76 * f(1), 0.12 + 0.76 * f(2), f(3), f(4) * 6.28, f(5) * 1.4)
    }
}

/// "4 of 5 done this week" as a bar that fills green to teal and sparkles,
/// with a cheer when the week is complete.
struct WeekProgressBar: View {
    let done: Int
    let due: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: CGFloat { due == 0 ? 0 : min(1, CGFloat(done) / CGFloat(due)) }

    var body: some View {
        if due > 0 {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(done >= due ? "Week complete!" : "\(done) of \(due) done this week")
                        .font(.system(.subheadline, weight: .heavy))
                        .foregroundStyle(done > 0 ? Palette.greenText : Palette.textSecondary)
                    Spacer()
                    if done > 0 {
                        Image(systemName: done >= due ? "trophy.fill" : "sparkles")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Celebrate.gradient)
                            .symbolEffect(.bounce, value: done)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.fill)
                        if done > 0 {
                            ZStack {
                                Celebrate.gradient
                                SparkleField(count: max(3, done * 2), seed: due, maxSize: 8)
                            }
                            .frame(width: max(14, geo.size.width * fraction))
                            .clipShape(Capsule())
                            .shadow(color: Palette.green.opacity(0.3), radius: 4, y: 1)
                        }
                    }
                }
                .frame(height: 12)
                .animation(reduceMotion ? Motion.reduced : Motion.draw, value: done)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(done >= due ? "Week complete, \(done) of \(due) sessions done" : "\(done) of \(due) sessions done this week")
        }
    }
}

/// The finished state, right under the session title: a green-to-teal band
/// with sparkles, so done reads as a win, not a footnote.
struct DoneBanner: View {
    let status: String

    private var skipped: Bool { status.hasPrefix("Skipped") }
    private var partial: Bool { status.hasPrefix(LogStatus.partial.label) }
    /// "30 min · effort 4 of 10" from "Done · 30 min · effort 4 of 10".
    private var detail: String { status.components(separatedBy: " · ").dropFirst().joined(separator: " · ") }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: skipped ? "forward.fill" : "checkmark.seal.fill")
                .font(.system(size: 24, weight: .bold))
            VStack(alignment: .leading, spacing: 1) {
                Text(skipped ? "Skipped" : partial ? "Part of it done. It counts." : "Workout done")
                    .font(.system(.headline, weight: .heavy))
                if !detail.isEmpty {
                    Text(detail).font(.system(.subheadline, weight: .semibold)).opacity(0.9)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(skipped ? Palette.textSecondary : .white)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if skipped {
                RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous).fill(Palette.fill)
            } else {
                ZStack {
                    Celebrate.gradient
                    SparkleField(count: 7, seed: 11, maxSize: 11)
                }
                .clipShape(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The drop's tip: a point at the top that swells into the card below.
struct Droplet: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.maxY),
                   control1: CGPoint(x: r.midX + r.width * 0.12, y: r.minY + r.height * 0.55),
                   control2: CGPoint(x: r.maxX - r.width * 0.2, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.midX, y: r.minY),
                   control1: CGPoint(x: r.minX + r.width * 0.2, y: r.maxY),
                   control2: CGPoint(x: r.midX - r.width * 0.12, y: r.minY + r.height * 0.55))
        p.closeSubpath()
        return p
    }
}
