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

    /// Numbers take the colour of the kind of work (design system:
    /// colour means something), so a run's numbers are blue and strength's teal.
    func color(for kind: TrainingKind) -> Color {
        kind == .rest ? Palette.textPrimary : kind.color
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
            let d = durationParts(s)
            out.append(StepMetric(value: d.value, caption: sets != nil ? "\(d.unit) each round" : d.unit, tone: .time))
        }
        if let kg = b.loadKg, kg > 0 {
            out.append(StepMetric(value: "\(kg.formatted(.number.precision(.fractionLength(0...1)))) kg", caption: "weight", tone: .load))
        }
        if let pace = b.targetPaceSKm {
            out.append(StepMetric(value: Pace.format(pace), caption: "per km", tone: .pace))
        } else if let level = b.targetRpe {
            out.append(StepMetric(value: Effort.word(level), caption: Effort.short(level), tone: .effort(level)))
        }
        return out
    }

    /// "45 seconds", "1 minute", "90 seconds", "5 minutes", "1 minute 30 seconds".
    /// Plain words, no short forms.
    static func duration(_ s: Int) -> String {
        let d = durationParts(s)
        return "\(d.value) \(d.unit)"
    }

    /// A big number and its unit: (45, seconds), (5, minutes), (2:30, minutes).
    static func durationParts(_ s: Int) -> (value: String, unit: String) {
        if s < 60 || (s < 120 && s % 60 != 0) { return ("\(s)", s == 1 ? "second" : "seconds") }
        if s % 60 == 0 { return ("\(s / 60)", s == 60 ? "minute" : "minutes") }
        return (String(format: "%d:%02d", s / 60, s % 60), "minutes")
    }
}

/// A session's exercises as rows: figure, name, big numbers, notes, and a
/// tap to open how to do it right on the card.
struct SessionSteps: View {
    let steps: [DayStep]
    @State private var openHowTo: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                row(step, number: i + 1)
            }
        }
    }

    private func row(_ step: DayStep, number: Int) -> some View {
        let entry = MoveLibrary.entry(step.exerciseID)
        let isOpen = openHowTo.contains(step.id)
        return VStack(alignment: .leading, spacing: Metrics.space3) {
            HStack(alignment: .top, spacing: Metrics.space3) {
                figure(step)
                    .overlay(alignment: .topLeading) {
                        Text("\(number)")
                            .font(Typo.numberTiny).monospacedDigit()
                            .foregroundStyle(Palette.card)
                            .frame(width: 22, height: 22)
                            .background(Palette.textPrimary, in: Circle())
                            .offset(x: -6, y: -6)
                            .accessibilityHidden(true)
                    }
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    Text(step.name).font(Typo.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if step.metrics.isEmpty {
                        if !step.plainDose.isEmpty {
                            Text(step.plainDose).font(Typo.subheadStrong)
                                .foregroundStyle(Palette.accentText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        FlowLayout(spacing: Metrics.space4) {
                            ForEach(Array(step.metrics.enumerated()), id: \.offset) { _, metric in
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(metric.value)
                                        .font(Typo.numberMedium).monospacedDigit()
                                        .foregroundStyle(metric.color(for: step.kind))
                                    Text(metric.caption)
                                        .font(Typo.caption)
                                        .foregroundStyle(Palette.textSecondary)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if entry != nil {
                    Image(systemName: "chevron.down")
                        .font(Typo.captionStrong)
                        .foregroundStyle(Palette.textSecondary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                }
            }
            if let notes = step.notes {
                Label(notes, systemImage: "info.circle.fill")
                    .font(Typo.subheadStrong)
                    .foregroundStyle(Palette.textPrimary)
                    .labelStyle(CueLabelStyle(color: Palette.accent))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let entry {
                if isOpen {
                    VStack(alignment: .leading, spacing: Metrics.space2) {
                        Text(entry.about).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(entry.cues, id: \.self) { cue in
                            Label(cue, systemImage: "checkmark.circle.fill")
                                .font(Typo.subheadStrong)
                                .labelStyle(CueLabelStyle(color: step.kind.color))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    Text("How to do it")
                        .font(Typo.captionStrong)
                        .foregroundStyle(Palette.accentText)
                }
            }
        }
        .padding(Metrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileBackground()
        .contentShape(Rectangle())
        .onTapGesture {
            guard entry != nil else { return }
            withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) {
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
        let size = Metrics.figureWell
        Group {
            if let move = MoveFigure.Move(exerciseID: step.exerciseID) {
                MoveFigure(move, size: size)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
            } else {
                Image(systemName: MoveCard(id: step.id, name: step.name, amount: step.amount,
                                           exerciseID: step.exerciseID, kind: step.kind).symbol)
                    .font(Typo.title2)
                    .foregroundStyle(step.kind.color)
                    .frame(width: size, height: size)
                    .background(step.kind.tint, in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
    }

    static func spoken(_ step: DayStep, number: Int) -> String {
        let dose = step.metrics.isEmpty ? step.plainDose : step.metrics.map { "\($0.value) \($0.caption)" }.joined(separator: ", ")
        return ["Step \(number). \(step.name)", dose, step.notes ?? ""].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// Move, Skip and With a Friend under a session: small secondary capsules.
struct SessionActions: View {
    var canInvite = false
    var onAction: (SessionSheet.Mode) -> Void

    var body: some View {
        HStack(spacing: Metrics.space2) {
            Button { onAction(.move) } label: { Label("Move", systemImage: "calendar") }
            Button { onAction(.skip) } label: { Label("Skip", systemImage: "forward.fill") }
            if canInvite {
                Button { onAction(.invite) } label: { Label("With a Friend", systemImage: "figure.2.arms.open") }
                    .accessibilityHint("Invite a training partner to this session")
            }
        }
        .buttonStyle(.secondarySmall)
    }
}

/// Start Workout: the white button on the hero card, or the primary
/// accent button anywhere else.
struct StartWorkoutButton: View {
    var onHero = false
    var action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Label("Start Workout", systemImage: "play.fill")
        }
        .buttonStyle(onHero ? AnyButtonStyle(OnHeroButtonStyle()) : AnyButtonStyle(PrimaryButtonStyle()))
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

/// Type-erased button style, so one button can switch styles.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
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
        VStack(spacing: Metrics.cardSpacing) {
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
        Card(padding: Metrics.space3) {
            VStack(spacing: Metrics.space3) {
                HStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                        dayTile(day, index: i)
                    }
                }
                let counted = days.flatMap(\.sessions).filter { !($0.status?.hasPrefix("Skipped") ?? false) }
                WeekProgressBar(done: counted.filter { $0.status != nil }.count, due: counted.count)
            }
        }
    }

    private func dayTile(_ day: DayPlan, index i: Int) -> some View {
        let isSelected = day.id == selected?.id
        return Button {
            withAnimation(reduceMotion ? Motion.reduced : Motion.smooth) { selection = day.id }
        } label: {
            VStack(spacing: Metrics.space2) {
                Text(day.letter).font(Typo.micro)
                    .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)
                Image(systemName: day.done ? "checkmark" : day.kind.symbol)
                    .font(Typo.subheadStrong)
                    .foregroundStyle(day.done ? Palette.onAccent : day.kind.color)
                    .frame(width: 36, height: 36)
                    .background {
                        // A finished day is a solid green tile with a check, so
                        // the week reads like a progress bar.
                        if day.done {
                            RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous).fill(Celebrate.gradient)
                        } else {
                            RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous).fill(day.kind.tint)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous)
                        .stroke(isSelected ? Palette.accent : day.isToday ? Palette.accent.opacity(0.35) : .clear,
                                lineWidth: isSelected ? 2.5 : 1.5))
                    .scaleEffect(isSelected ? 1.06 : 1)
                    .popIn(delay: 0.3 + Double(i) * Motion.stagger)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.name), \(day.title)\(day.done ? ", done" : "")\(day.isToday ? ", today" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Day card

    /// Today's session still to do: it becomes the screen's hero card.
    private func heroSession(_ day: DayPlan) -> DaySession? {
        guard day.isToday else { return nil }
        return day.sessions.first { $0.status == nil && $0.canStart }
    }

    @ViewBuilder
    private func dayCard(_ day: DayPlan) -> some View {
        if let hero = heroSession(day) {
            VStack(spacing: Metrics.cardSpacing) {
                heroCard(day, session: hero)
                    .overlay(alignment: .topLeading) { droplet(Palette.hero) }
                detailsCard(day, hero: hero)
            }
        } else {
            plainCard(day)
                .overlay(alignment: .topLeading) { droplet(Palette.card) }
        }
    }

    /// The electric blue hero: kind and day, the title, the session length
    /// rolling in, one line from the coach and Start Workout.
    private func heroCard(_ day: DayPlan, session: DaySession) -> some View {
        HeroCard {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                HStack(spacing: Metrics.space2) {
                    HeroChip(session.kind.label, symbol: session.kind.symbol)
                    HeroChip(day.heading)
                }
                Text(session.title).font(Typo.title2)
                    .fixedSize(horizontal: false, vertical: true)
                if session.minutes > 0 {
                    HStack(alignment: .lastTextBaseline, spacing: Metrics.space2) {
                        HeroNumber("\(session.minutes)")
                        Text(session.minutes == 1 ? "minute" : "minutes").font(Typo.title3)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text(day.motivation).font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                StartWorkoutButton(onHero: true) { onStart(session.id) }
                    .padding(.top, Metrics.space1)
            }
        }
    }

    /// Under the hero: every exercise in full, why it's in the plan, log and
    /// Move, Skip, With a Friend.
    private func detailsCard(_ day: DayPlan, hero: DaySession) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                details(hero)
                ForEach(day.sessions.filter { $0.id != hero.id }) { other in
                    Divider().overlay(Palette.separator)
                    sessionView(other)
                }
            }
        }
    }

    /// Any other day, or today once it's done.
    private func plainCard(_ day: DayPlan) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                Text(day.isToday ? "Today · \(day.heading)" : day.heading)
                    .font(Typo.captionStrong)
                    .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)

                // One place says the day is done: the coach's line turns into
                // a solid green banner with a check.
                if day.done {
                    Label {
                        Text(day.motivation).font(Typo.headline)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").font(Typo.title2)
                            .symbolEffect(.bounce, value: day.done)
                    }
                    .foregroundStyle(Palette.onAccent)
                    .padding(Metrics.space3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.success, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
                    .accessibilityLabel("Done. \(day.motivation)")
                } else {
                    Text(day.motivation).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if day.sessions.isEmpty {
                    HStack(spacing: Metrics.space3) {
                        IconTile(TrainingKind.rest.symbol, color: TrainingKind.rest.color, tint: TrainingKind.rest.tint)
                        Text("Rest day").font(Typo.headline)
                    }
                }
                ForEach(day.sessions) { session in
                    sessionView(session)
                }
            }
        }
    }

    private func droplet(_ color: Color) -> some View {
        GeometryReader { geo in
            Droplet()
                .fill(color)
                .frame(width: 28, height: 14)
                .offset(x: tipX(width: geo.size.width) - 14, y: -13)
                .animation(reduceMotion ? nil : Motion.smooth, value: selectedIndex)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func sessionView(_ session: DaySession) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            SessionHeader(title: session.title, kind: session.kind, minutes: session.minutes,
                          exercises: session.steps.count)
            if let status = session.status {
                DoneBanner(status: status)
            }
            if session.status == nil && session.canStart {
                StartWorkoutButton { onStart(session.id) }
            }
            details(session)
        }
    }

    /// Steps, why, log and actions for one session.
    @ViewBuilder
    private func details(_ session: DaySession) -> some View {
        if !session.steps.isEmpty {
            SessionSteps(steps: session.steps)
        } else if !session.chips.isEmpty {
            FlowChips(chips: session.chips.map { PlainWords.clean($0) })
        }
        if let why = session.rationale {
            Label(PlainWords.clean(why), systemImage: "lightbulb.fill")
                .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if session.status == nil && session.canLog, let onLog {
            Button { onLog(session.id) } label: {
                Text(session.canStart ? "Already Done? Log It" : "Did It? Log It")
                    .frame(maxWidth: .infinity, minHeight: Metrics.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(Typo.subheadStrong)
            .foregroundStyle(Palette.accentText)
        }
        if session.canEdit, let onAction {
            SessionActions(canInvite: session.canInvite) { onAction(session.id, $0) }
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
        HStack(spacing: Metrics.space3) {
            Image(systemName: kind.symbol)
                .font(Typo.title3)
                .foregroundStyle(kind.color)
                .frame(width: 44, height: 44)
                .background(kind.tint, in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.title3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(meta).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var meta: String {
        var parts = [kind.label]
        if minutes > 0 { parts.append("\(minutes) minutes") }
        if exercises > 1 { parts.append("\(exercises) exercises") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Celebrating done work

enum Celebrate {
    /// Finished work is solid green (success), always with a check.
    static let gradient = Palette.success
}

/// "4 of 5 done this week" as a bar that fills green to teal, with a
/// trophy when the week is complete.
struct WeekProgressBar: View {
    let done: Int
    let due: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: CGFloat { due == 0 ? 0 : min(1, CGFloat(done) / CGFloat(due)) }

    var body: some View {
        if due > 0 {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                HStack {
                    HStack(spacing: Metrics.space1) {
                        RollingNumber("\(done)", font: Typo.numberSmall)
                            .foregroundStyle(done > 0 ? Palette.successText : Palette.textSecondary)
                        Text(done >= due ? "of \(due) done. Week complete." : "of \(due) done this week")
                            .font(Typo.subheadStrong)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    if done >= due {
                        Image(systemName: "trophy.fill")
                            .font(Typo.subheadStrong)
                            .foregroundStyle(Celebrate.gradient)
                            .symbolEffect(.bounce, value: done)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.fill)
                        if done > 0 {
                            Capsule().fill(Celebrate.gradient)
                                .frame(width: max(12, geo.size.width * fraction))
                        }
                    }
                }
                .frame(height: 8)
                .animation(reduceMotion ? Motion.reduced : Motion.draw, value: done)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(done >= due ? "Week complete, \(done) of \(due) sessions done" : "\(done) of \(due) sessions done this week")
        }
    }
}

/// What was logged, right under the session title: "Done · 30 min ·
/// effort 4 of 10" on a light green line (grey when skipped). The day's
/// green banner above does the celebrating.
struct DoneBanner: View {
    let status: String

    private var skipped: Bool { status.hasPrefix("Skipped") }

    var body: some View {
        Label(status, systemImage: skipped ? "forward.fill" : "checkmark.circle.fill")
            .font(Typo.subheadStrong)
            .foregroundStyle(skipped ? Palette.textSecondary : Palette.greenText)
            .padding(.horizontal, Metrics.space3).frame(minHeight: 36)
            .background(skipped ? Palette.fill : Palette.greenTint, in: Capsule())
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
