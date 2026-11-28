import DesignSystem
import HyroxCore
import SwiftUI

/// One move in the session sheet's carousel.
struct MoveCard: Identifiable, Equatable {
    var id: String
    var name: String
    var amount: String
    var target: String?
    var exerciseID: String?
    var kind: TrainingKind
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
        if let rpe { parts.append("RPE \(rpe)") }
        if !moves.isEmpty { parts.append("\(moves.count) move\(moves.count == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}

enum SkipReason: String, CaseIterable, Identifiable {
    case tired = "Tired", sore = "Sore", noTime = "No time", other = "Other"
    var id: String { rawValue }
}

/// Plan tap, option B (design spec "Plan tap: bottom sheet"): the session
/// as a sheet over the plan, with a carousel of looping move figures, why
/// it's in the plan, and Start, Move or Skip in place.
struct SessionSheet: View {
    let model: SessionSheetModel
    var onStart: () -> Void
    var onMove: (LocalDay) -> Void
    var onSkip: (SkipReason) -> Void
    var onClose: () -> Void

    private enum Mode { case actions, move, skip }
    @State private var mode: Mode = .actions
    @State private var chosenDay: LocalDay?
    @State private var reason: SkipReason?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if !model.moves.isEmpty { carousel }
                if let why = model.why {
                    Label(why, systemImage: "lightbulb.fill")
                        .font(Typo.subhead)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                        .riseIn(delay: 0.2)
                }
                ZStack {
                    switch mode {
                    case .actions: actions.transition(slide)
                    case .move: movePicker.transition(slide)
                    case .skip: skipPicker.transition(slide)
                    }
                }
                .animation(reduceMotion ? Motion.reduced : .easeOut(duration: 0.28), value: mode)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 20)
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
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
                Text(model.title).font(.system(size: 22, weight: .heavy))
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Carousel

    private var carousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(Array(model.moves.enumerated()), id: \.element.id) { i, move in
                    moveCard(move).popIn(delay: 0.1 + Double(i) * 0.06)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20)
        }
        .scrollTargetBehavior(.viewAligned)
        .padding(.horizontal, -20)
    }

    private func moveCard(_ move: MoveCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let figure = MoveFigure.Move(exerciseID: move.exerciseID) {
                    MoveFigure(figure, size: 116)
                } else {
                    Image(systemName: move.kind.symbol)
                        .font(.system(size: 44, weight: .bold))
                        .foregroundStyle(move.kind.color)
                        .frame(width: 116, height: 116)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity)
            Text(move.name).font(.system(.subheadline, weight: .bold)).lineLimit(2).minimumScaleFactor(0.85)
            Text(move.amount).font(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
            if let target = move.target {
                Text(target)
                    .font(.system(.caption, weight: .bold))
                    .padding(.horizontal, 8).frame(minHeight: 22)
                    .background(Palette.card, in: Capsule())
                    .foregroundStyle(move.kind.color)
            }
        }
        .padding(12)
        .frame(width: 150, alignment: .topLeading)
        .frame(minHeight: 210, alignment: .top)
        .background(move.kind.tint, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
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
                     exerciseID: b.exerciseId, kind: Self.kind(of: b.exerciseId, in: session))
        }
        self.init(
            id: session.id.uuidString, title: session.title, kind: session.kind,
            dayLabel: session.scheduledOn.date().formatted(.dateTime.weekday(.wide)),
            minutes: session.targetMinutes, rpe: session.targetRpe, moves: moves, why: session.rationale,
            canStart: !isDone && session.status == .planned,
            moveOptions: isDone ? [] : Self.moveOptions(for: session, plan: plan),
            canEdit: !isDone)
    }

    /// The next three free days from the session's day (or today), before
    /// race day. The server checks the same rules.
    static func moveOptions(for session: PlannedSession, plan: PlanTree, today: LocalDay = .today) -> [MoveOption] {
        let taken = Set(plan.weeks.flatMap(\.sessions).filter { $0.id != session.id && $0.status == .planned }.map(\.scheduledOn))
        let race = plan.goal?.raceDate
        let from = max(today, session.scheduledOn)
        let weekEnd = plan.week(for: session.scheduledOn).map { $0.startDate.adding(days: 6) }
        var options: [MoveOption] = []
        var day = from.adding(days: 1)
        while options.count < 3 && day <= plan.endDate {
            if let race, day >= race { break }
            if !taken.contains(day) {
                let note = weekEnd.map { day > $0 } == true ? "next week"
                    : taken.contains(day.adding(days: -1)) ? "rest day now" : "after rest"
                options.append(MoveOption(day: day, note: note))
            }
            day = day.adding(days: 1)
        }
        return options
    }

    static func amount(_ b: PlanBlock) -> String {
        let sets = b.sets.map { "\($0) × " } ?? ""
        if let reps = b.reps { return "\(sets)\(reps) reps" }
        if let m = b.distanceM { return m >= 1000 && m % 100 == 0 ? "\(sets)\(Double(m) / 1000) km".replacingOccurrences(of: ".0 km", with: " km") : "\(sets)\(m) m" }
        if let s = b.durationS { return s >= 120 ? "\(sets)\(s / 60) min" : "\(sets)\(s) s" }
        return b.detail
    }

    static func target(_ b: PlanBlock) -> String? {
        if let kg = b.loadKg, kg > 0 { return "\(kg.formatted(.number.precision(.fractionLength(0...1)))) kg" }
        if let pace = b.targetPaceSKm { return "\(Pace.format(pace)) /km" }
        if let rpe = b.targetRpe { return "RPE \(rpe)" }
        return nil
    }

    static func kind(of exerciseID: String?, in session: PlannedSession) -> TrainingKind {
        switch exerciseID {
        case "run": .run
        case "skierg", "sled_push", "sled_pull", "burpee_broad_jump", "row", "farmers_carry", "sandbag_lunges", "wall_balls": .stations
        case "bike", "mobility": .recovery
        case nil: session.kind
        default: .strength
        }
    }
}
