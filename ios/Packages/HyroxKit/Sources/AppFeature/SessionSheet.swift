import DesignSystem
import HyroxCore
import SwiftUI

/// One move in the session sheet's write-up.
struct MoveCard: Identifiable, Equatable {
    var id: String
    var name: String
    var amount: String
    var target: String?
    var exerciseID: String?
    var kind: TrainingKind
    /// How to do it in this session: "Conversational pace", "2 min easy jog between".
    var notes: String? = nil

    /// A symbol for moves without a figure.
    var symbol: String {
        switch exerciseID {
        case "bike": "figure.outdoor.cycle"
        case "row": "figure.rower"
        case "skierg": "figure.skiing.crosscountry"
        case "mobility": "figure.flexibility"
        default: kind.symbol
        }
    }
}

/// A day the session can move to, with a note for the tile.
struct MoveOption: Identifiable, Equatable {
    var day: LocalDay
    var note: String
    var id: String { day.iso }
}

/// What the sheet shows. Built from a live session or a sample one.
struct SessionSheetModel: Identifiable, Equatable {
    var id: String
    var title: String
    var kind: TrainingKind
    var dayLabel: String
    var minutes: Int
    var rpe: Int?
    var moves: [MoveCard]
    var why: String?
    var canStart: Bool
    /// Empty for the sample plan: moving and skipping need your own plan.
    var moveOptions: [MoveOption]
    var canEdit: Bool

    var headerLine: String {
        var parts = [dayLabel]
        if minutes > 0 { parts.append("\(minutes) min") }
        if let rpe { parts.append(Effort.label(rpe)) }
        if !moves.isEmpty { parts.append("\(moves.count) move\(moves.count == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}

enum SkipReason: String, CaseIterable, Identifiable {
    case tired = "Tired", sore = "Sore", noTime = "No time", other = "Other"
    var id: String { rawValue }
}

/// Plan tap: one step to everything (Prakhar, 2026-11-28, replacing the
/// half-height option B). Tapping a session opens the full sheet with the
/// header, why it's in the plan and a write-up of each exercise; Start,
/// Move and Skip stay pinned at the bottom.
struct SessionSheet: View {
    let model: SessionSheetModel
    var onStart: () -> Void
    var onMove: (LocalDay) -> Void
    var onSkip: (SkipReason) -> Void
    var onClose: () -> Void
    /// Your own upcoming session, when you have a training partner: shows
    /// Train Together, which invites them to it.
    var trainTogether: PlannedSession? = nil
    /// Where the sheet opens: Move and Skip on the Today card open it
    /// straight to their picker; With a Friend straight to the invite.
    var initialMode: Mode = .actions

    enum Mode { case actions, move, skip, invite }
    @State private var inviting = false
    @State private var mode: Mode = .actions
    @State private var chosenDay: LocalDay?
    @State private var reason: SkipReason?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                header
                writeUp
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            VStack(spacing: 0) {
                Divider().overlay(Palette.separator)
                ZStack {
                    switch mode {
                    case .actions, .invite: actions.transition(slide)
                    case .move: movePicker.transition(slide)
                    case .skip: skipPicker.transition(slide)
                    }
                }
                .animation(reduceMotion ? Motion.reduced : .easeOut(duration: 0.28), value: mode)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 12)
            }
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .sheet(isPresented: $inviting) {
            if let trainTogether { TrainInviteSheet(session: trainTogether) }
        }
        .onAppear {
            if initialMode == .invite { inviting = trainTogether != nil } else { mode = initialMode }
        }
    }

    private var slide: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            IconTile(model.kind.symbol, color: model.kind.color, tint: model.kind.tint, size: 48).popIn()
            VStack(alignment: .leading, spacing: 2) {
                Text(model.headerLine).font(.system(.footnote, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                Text(model.title).font(.system(size: 22, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.85)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button { onClose() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(Palette.fill, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    @ViewBuilder
    private func figure(_ move: MoveCard, size: CGFloat) -> some View {
        if let figure = MoveFigure.Move(exerciseID: move.exerciseID) {
            MoveFigure(figure, size: size)
        } else {
            Image(systemName: move.symbol)
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(move.kind.color)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    // MARK: Write-up

    private var writeUp: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let why = model.why {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Why it's in your plan", systemImage: "lightbulb.fill")
                            .font(.system(.footnote, weight: .bold)).foregroundStyle(Palette.accentText)
                        Text(why).font(Typo.subhead)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                    .riseIn()
                }
                ForEach(Array(model.moves.enumerated()), id: \.element.id) { i, move in
                    exerciseCard(move).riseIn(i + 1)
                }
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func exerciseCard(_ move: MoveCard) -> some View {
        let entry = MoveLibrary.entry(move.exerciseID)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                figure(move, size: 76)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text(move.name).font(.system(.headline, weight: .bold))
                    HStack(spacing: 6) {
                        pill(move.amount, color: Palette.textPrimary, background: Palette.fill)
                        if let target = move.target { pill(target, color: move.kind.color, background: move.kind.tint) }
                    }
                }
                Spacer(minLength: 0)
            }
            if let notes = move.notes {
                Label(notes, systemImage: "info.circle.fill")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Palette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let entry {
                Text(entry.about).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(entry.cues, id: \.self) { cue in
                        Label(cue, systemImage: "checkmark.circle.fill")
                            .font(.system(.subheadline, weight: .semibold))
                            .labelStyle(CueLabelStyle(color: Palette.green))
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func pill(_ text: String, color: Color, background: Color) -> some View {
        Text(text)
            .font(.system(.caption, weight: .bold))
            .padding(.horizontal, 8).frame(minHeight: 22)
            .foregroundStyle(color)
            .background(background, in: Capsule())
            .lineLimit(1)
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: 10) {
            if model.canStart {
                Button { onStart() } label: { Label("Start Workout", systemImage: "play.fill") }
                    .buttonStyle(.primary)
            }
            if model.canEdit {
                HStack(spacing: 10) {
                    Button { mode = .move } label: { Label("Move", systemImage: "calendar") }
                        .buttonStyle(TintButtonStyle(foreground: Palette.accentText, background: Palette.blueTint))
                        .disabled(model.moveOptions.isEmpty)
                    Button { mode = .skip } label: { Label("Skip", systemImage: "forward.fill") }
                        .buttonStyle(TintButtonStyle(foreground: Palette.textPrimary, background: Palette.fill))
                    if trainTogether != nil {
                        Button { inviting = true } label: { Label("With a Friend", systemImage: "figure.2.arms.open") }
                            .buttonStyle(TintButtonStyle(foreground: Palette.tealText, background: Palette.tealTint))
                            .accessibilityLabel("Train together")
                            .accessibilityHint("Invite a training partner to this session")
                    }
                }
            } else {
                Text("Make the plan yours to move or skip sessions.")
                    .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var movePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Move to").font(Typo.headline)
            HStack(spacing: 8) {
                ForEach(model.moveOptions) { option in
                    let isOn = chosenDay == option.day
                    Button { chosenDay = option.day } label: {
                        VStack(spacing: 4) {
                            Text(option.day.weekdayShort()).font(.system(.headline, weight: .heavy))
                            Text(option.day.date().formatted(.dateTime.day().month(.abbreviated))).font(Typo.caption2)
                            Text(option.note).font(Typo.caption2).foregroundStyle(isOn ? Palette.onAccent.opacity(0.85) : Palette.textSecondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 76)
                        .foregroundStyle(isOn ? Palette.onAccent : Palette.textPrimary)
                        .background(isOn ? Palette.accent : Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            HStack(spacing: 10) {
                Button { mode = .actions } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.outline).frame(width: 72).accessibilityLabel("Back")
                Button(chosenDay.map { "Move to \($0.date().formatted(.dateTime.weekday(.wide)))" } ?? "Pick a Day") {
                    if let chosenDay { onMove(chosenDay) }
                }
                .buttonStyle(.primary)
                .disabled(chosenDay == nil)
            }
        }
    }

    private var skipPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Why skip?").font(Typo.headline)
            Text("Your weekly check-in uses this to suggest how to rebalance. Nothing changes on its own.")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
            HStack(spacing: 8) {
                ForEach(SkipReason.allCases) { r in
                    let isOn = reason == r
                    Button(r.rawValue) { reason = r }
                        .font(.system(.subheadline, weight: .semibold))
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .foregroundStyle(isOn ? Palette.onAccent : Palette.textPrimary)
                        .background(isOn ? Palette.accent : Palette.card, in: Capsule())
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            HStack(spacing: 10) {
                Button { mode = .actions } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.outline).frame(width: 72).accessibilityLabel("Back")
                Button("Skip Session") { onSkip(reason ?? .other) }
                    .buttonStyle(TintButtonStyle(foreground: .white, background: Palette.textSecondary))
            }
        }
    }
}

/// A cue with a coloured check mark.
struct CueLabelStyle: LabelStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
    }
}

/// A full-width capsule button on a tint.
struct TintButtonStyle: ButtonStyle {
    var foreground: Color
    var background: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: Metrics.buttonHeight)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// "Moved to Sat 6 Dec" with Undo, popping in at the top of Plan.
struct UndoBanner: View {
    let text: String
    var onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green)
            Text(text).font(.system(.subheadline, weight: .semibold)).lineLimit(2)
            Spacer(minLength: 8)
            Button("Undo", action: onUndo)
                .font(.system(.subheadline, weight: .bold))
                .foregroundStyle(Palette.accentText)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }
}

// MARK: - Building the model

extension SessionSheetModel {
    /// A planned session from the person's own plan.
    init(session: PlannedSession, week: PlanWeek, plan: PlanTree, isDone: Bool) {
        let moves = session.blocks.sorted { $0.position < $1.position }.map { b in
            MoveCard(id: b.id.uuidString, name: b.label, amount: Self.amount(b), target: Self.target(b),
                     exerciseID: b.exerciseId, kind: Self.kind(of: b.exerciseId, in: session),
                     notes: PlainWords.clean(b.notes.flatMap { $0.isEmpty ? nil : $0 }))
        }
        self.init(
            id: session.id.uuidString, title: session.title, kind: session.kind,
            dayLabel: session.scheduledOn.date().formatted(.dateTime.weekday(.wide)),
            minutes: session.targetMinutes, rpe: session.targetRpe, moves: moves, why: PlainWords.clean(session.rationale),
            canStart: !isDone && session.status == .planned,
            moveOptions: isDone ? [] : Self.moveOptions(for: session, plan: plan),
            canEdit: !isDone)
    }

    /// Up to three free days in the session's own week, from today on and
    /// before race day: later days first, then earlier ones. The server only
    /// accepts moves inside the week, so the sheet never offers next week.
    static func moveOptions(for session: PlannedSession, plan: PlanTree, today: LocalDay = .today) -> [MoveOption] {
        guard let week = plan.week(for: session.scheduledOn),
              session.scheduledOn >= week.startDate else { return [] }  // warm-up days stay put
        let taken = Set(week.sessions.filter { $0.id != session.id && $0.status == .planned }.map(\.scheduledOn))
        let race = plan.goal?.raceDate
        let days = (0..<7).map { week.startDate.adding(days: $0) }.filter { day in
            day != session.scheduledOn && day >= today && !taken.contains(day) && (race.map { day < $0 } ?? true)
        }
        let ordered = days.filter { $0 > session.scheduledOn } + days.filter { $0 < session.scheduledOn }
        return ordered.prefix(3).map { day in
            MoveOption(day: day, note: taken.contains(day.adding(days: -1)) ? "rest day now" : "after rest")
        }
    }

    /// "3 sets of 10 reps", "8 rounds of 1 min", "4 rounds of 50 m", "8 km".
    static func amount(_ b: PlanBlock) -> String {
        let sets = b.sets.flatMap { $0 > 1 ? $0 : nil }
        if let reps = b.reps { return sets.map { "\($0) sets of \(reps) reps" } ?? "\(reps) reps" }
        let dose: String? = b.distanceM.map(WorkoutPlan.distance) ?? b.durationS.map(StepMetric.duration)
        guard let dose else { return PlainWords.clean(b.detail) }
        return sets.map { "\($0) rounds of \(dose)" } ?? dose
    }

    static func target(_ b: PlanBlock) -> String? {
        if let kg = b.loadKg, kg > 0 { return "\(kg.formatted(.number.precision(.fractionLength(0...1)))) kg" }
        if let pace = b.targetPaceSKm { return "\(Pace.format(pace)) per km" }
        if let rpe = b.targetRpe { return Effort.label(rpe) }
        return nil
    }

    static func kind(of exerciseID: String?, in session: PlannedSession) -> TrainingKind {
        switch exerciseID {
        case "run": .run
        case "skierg", "sled_push", "sled_pull", "burpee_broad_jump", "row", "farmers_carry", "sandbag_lunges", "wall_balls": .stations
        // A bike block standing in for a run keeps the run's colour.
        case "bike": session.kind == .run ? .run : .recovery
        case "mobility": .recovery
        case nil: session.kind
        default: .strength
        }
    }
}
