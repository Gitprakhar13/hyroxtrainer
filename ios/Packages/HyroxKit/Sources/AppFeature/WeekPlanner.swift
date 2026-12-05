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
}

/// One exercise on the day card: "Jog", "8 × 1 min", "RPE 4",
/// "Walk 90 s after each jog".
struct DayStep: Identifiable, Equatable {
    var id: String
    var name: String
    var amount: String
    var target: String?
    var notes: String?

    /// A session's blocks in plan order, with the same reps, paces and
    /// rest the session sheet shows.
    static func steps(for session: PlannedSession) -> [DayStep] {
        session.blocks.sorted { $0.position < $1.position }.map { b in
            let hasDose = b.reps != nil || b.distanceM != nil || b.durationS != nil
            return DayStep(id: b.id.uuidString, name: b.label, amount: hasDose ? SessionSheetModel.amount(b) : "",
                           target: SessionSheetModel.target(b),
                           notes: b.notes.flatMap { $0.isEmpty ? nil : $0 })
        }
    }
}

/// A session's exercises as numbered rows, every one in full.
struct SessionSteps: View {
    let steps: [DayStep]
    var onGradient = false

    var body: some View {
        let secondary = onGradient ? Palette.onGradientSecondary : Palette.textSecondary
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(i + 1)")
                        .font(.system(.caption, weight: .heavy)).monospacedDigit()
                        .frame(width: 24, height: 24)
                        .foregroundStyle(onGradient ? Palette.accentText : Palette.onAccent)
                        .background(onGradient ? Color.white : Palette.accent, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(step.name).font(.system(.subheadline, weight: .bold))
                            .fixedSize(horizontal: false, vertical: true)
                        let dose = [step.amount, step.target ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !dose.isEmpty {
                            Text(dose).font(.system(.subheadline, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(onGradient ? Color.white : Palette.accentText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let notes = step.notes {
                            Text(notes).font(Typo.caption).foregroundStyle(secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(onGradient ? Color.white.opacity(0.14) : Palette.background,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Step \(i + 1). \(step.name). \(step.amount) \(step.target ?? ""). \(step.notes ?? "")")
            }
        }
    }
}

/// Today's week as seven tiles. Tapping a day opens a card under the strip
/// that grows out of that day like a drop, with the day's session and a
/// line of encouragement (V4 feedback item 5).
struct WeekPlanner: View {
    let days: [DayPlan]
    var onStart: (String) -> Void
    var onLog: ((String) -> Void)? = nil
    /// Opens the session sheet (how to do each move, Move, Skip).
    var onOpen: ((String) -> Void)? = nil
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
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                    let isSelected = day.id == selected?.id
                    Button {
                        withAnimation(reduceMotion ? Motion.reduced : Motion.pop) { selection = day.id }
                    } label: {
                        VStack(spacing: 6) {
                            Text(day.letter).font(.system(.caption, weight: .bold))
                                .foregroundStyle(day.isToday ? Palette.accentText : Palette.textSecondary)
                            Image(systemName: day.done ? "checkmark" : day.kind.symbol)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(day.done ? .white : day.kind.color)
                                .frame(width: 36, height: 36)
                                .background(day.done ? Palette.green : day.kind.tint,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
            }
        }
    }

    // MARK: Day card

    private func dayCard(_ day: DayPlan) -> some View {
        let onGradient = day.isToday
        let secondary = onGradient ? Palette.onGradientSecondary : Palette.textSecondary
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(day.isToday ? "Today · \(day.heading)" : day.heading)
                    .font(.system(.footnote, weight: .semibold)).foregroundStyle(secondary)
                Spacer()
                if day.done {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .font(.system(.footnote, weight: .bold))
                        .foregroundStyle(onGradient ? .white : Palette.greenText)
                }
            }

            Label {
                Text(day.motivation).font(.system(.subheadline, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "sparkles").foregroundStyle(onGradient ? .white : Palette.accent)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onGradient ? Color.white.opacity(0.16) : Palette.blueTint,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if day.sessions.isEmpty {
                HStack(spacing: 12) {
                    IconTile(TrainingKind.rest.symbol, color: TrainingKind.rest.color, tint: TrainingKind.rest.tint)
                    Text("Rest day").font(Typo.headline)
                }
            }
            ForEach(day.sessions) { session in
                sessionView(session, onGradient: onGradient, secondary: secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .foregroundStyle(onGradient ? .white : Palette.textPrimary)
        .background {
            if onGradient {
                Palette.cardGradient
            } else {
                Palette.card
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay(alignment: .topLeading) {
            GeometryReader { geo in
                Droplet()
                    .fill(onGradient ? Color(hex: 0x0A66D8) : Palette.card)  // the gradient's first stop
                    .frame(width: 28, height: 14)
                    .offset(x: tipX(width: geo.size.width) - 14, y: -13)
                    .animation(reduceMotion ? nil : Motion.pop, value: selectedIndex)
            }
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func sessionView(_ session: DaySession, onGradient: Bool, secondary: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: session.kind.symbol)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(onGradient ? .white : session.kind.color)
                    .frame(width: 44, height: 44)
                    .background(onGradient ? AnyShapeStyle(Color.white.opacity(0.2)) : AnyShapeStyle(session.kind.tint),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).font(.system(.title3, weight: .heavy))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(session.kind.label)\(session.minutes > 0 ? " · \(session.minutes) min" : "")")
                        .font(Typo.caption).foregroundStyle(secondary)
                }
                Spacer(minLength: 0)
                if let onOpen {
                    OptionsButton(onGradient: onGradient) { onOpen(session.id) }
                }
            }
            if !session.steps.isEmpty {
                SessionSteps(steps: session.steps, onGradient: onGradient)
            } else if !session.chips.isEmpty {
                if onGradient {
                    FlowChips(chips: session.chips)
                } else {
                    Text(session.chips.joined(separator: " · ")).font(Typo.caption).foregroundStyle(secondary)
                }
            }
            if let why = session.rationale {
                Label(why, systemImage: "lightbulb.fill").font(Typo.caption).foregroundStyle(secondary)
            }
            if let status = session.status {
                Label(status, systemImage: status == "Skipped" ? "forward.fill" : "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(onGradient ? .white : Palette.greenText)
            } else if session.canStart {
                Button { onStart(session.id) } label: { Label("Start Workout", systemImage: "play.fill") }
                    .buttonStyle(.onGradient)
            }
            if session.status == nil && session.canLog, let onLog {
                Button { onLog(session.id) } label: {
                    Text(session.canStart ? "Already Done? Log It" : "Did It? Log It")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(onGradient ? .white : Palette.accentText)
            }
        }
    }
}

/// The "…" beside a session title: opens the sheet with how to do each
/// move, and Move, Skip or train with a friend.
struct OptionsButton: View {
    var onGradient = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(onGradient ? .white : Palette.accentText)
                .frame(width: 34, height: 34)
                .background(onGradient ? Color.white.opacity(0.2) : Palette.blueTint, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Session options")
        .accessibilityHint("How to do each move, and move or skip this session")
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
