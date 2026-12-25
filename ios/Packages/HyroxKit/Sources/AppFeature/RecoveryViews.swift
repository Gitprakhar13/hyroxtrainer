import DesignSystem
import HyroxCore
import SwiftUI

// How the body is doing this morning (Prakhar, 2026-12-25): one line on
// Today, the four signs behind it, and sleep. No score, ring or traffic
// light: a sign is inside your own normal range, or it isn't.

/// Today's line, and the offer of an easier workout when two or more signs
/// are off.
struct RecoveryNotice: View {
    @Environment(AppModel.self) private var app
    var restDay = false
    @State private var showSigns = false

    var body: some View {
        if let recovery = app.coach.recovery {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                Button { showSigns = true } label: {
                    HStack(spacing: Metrics.space3) {
                        if recovery.isKnown { SignBars(recovery: recovery) }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(recovery.headline(restDay: restDay)).font(Typo.headline)
                            Text(recovery.countLine).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                    .frame(minHeight: Metrics.hitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows each body sign")
                .accessibilityIdentifier("recoveryLine")
                if let offer = app.coach.easierToday {
                    EasierTodayOffer(offer: offer)
                }
            }
            .animation(Motion.smooth, value: app.coach.easierToday)
            .navigationDestination(isPresented: $showSigns) { RecoveryView() }
        }
    }
}

/// One small bar for each sign with a reading: ink when normal, grey when off.
private struct SignBars: View {
    let recovery: Recovery

    var body: some View {
        let normal = recovery.judged.count - recovery.off.count
        HStack(spacing: Metrics.space1 / 2) {
            ForEach(0..<recovery.judged.count, id: \.self) { i in
                Capsule().fill(i < normal ? Palette.textPrimary : Palette.separator)
                    .frame(width: Metrics.space1, height: Metrics.space5)
            }
        }
        // As wide as the symbols of the lines below, so the words line up.
        .frame(width: Metrics.space6)
        .accessibilityHidden(true)
    }
}

/// "Make today easier?" with the reason, straight on the page as the second
/// half of the recovery line. Nothing changes without a tap. Its buttons are
/// quieter than Start Workout, which stays the loud one. Swiping it right
/// keeps the plan, as on the coach's suggestions.
private struct EasierTodayOffer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let offer: CoachModel.EasierToday

    /// How far it is dragged to the right.
    @State private var offset: CGFloat = 0
    /// Decided on the first move of a drag, so scrolling the page never
    /// drags the offer sideways.
    @State private var horizontal: Bool?
    @State private var dismissed = false
    @AppStorage("easierSwipeHintShown") private var hintShown = false

    /// Past this, or flicked fast enough, letting go keeps the plan.
    private let threshold: CGFloat = 110

    var body: some View {
        let busy = app.coach.working != nil
        VStack(alignment: .leading, spacing: Metrics.space3) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Make today easier?").font(Typo.headline)
                Text(detail).font(Typo.subhead)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: Metrics.space2) {
                Button { tapped { Task { await app.coach.makeEasier(offer) } } } label: {
                    if busy { ProgressView() } else { Text("Make It Easier") }
                }
                .buttonStyle(.secondary)
                Button("Keep the Plan") { tapped { keep() } }
                    .buttonStyle(.outline)
            }
            .disabled(busy)
            if let message = app.coach.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Covers the "Not now" behind it until it moves.
        .background(Palette.background)
        .offset(x: offset)
        .opacity(dismissed ? 0 : 1)
        // Under the words of the line above, past its bars. Outside the
        // cover, so the margin never hides "Not now".
        .padding(.leading, Metrics.space6 + Metrics.space3)
        .background(alignment: .leading) {
            Label("Not now", systemImage: "xmark.circle.fill")
                .font(Typo.subheadStrong).foregroundStyle(Palette.textSecondary)
                .opacity(Double(min(1, max(0, offset / threshold))))
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(drag(busy: busy))
        .sensoryFeedback(.impact(weight: .light), trigger: offset >= threshold) { _, crossed in crossed }
        .transition(.opacity)
        .accessibilityIdentifier("easierToday")
        .task { await nudgeOnce() }
    }

    /// A swipe that starts on a button is a swipe, not a tap.
    private func tapped(_ action: () -> Void) {
        guard horizontal != true, !dismissed else { return }
        action()
    }

    private func drag(busy: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !busy, !dismissed else { return }
                if horizontal == nil {
                    horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.2
                }
                guard horizontal == true else { return }
                let x = value.translation.width
                // Rubber band to the left: it only goes right.
                offset = x > 0 ? x : x / 5
            }
            .onEnded { value in
                // The button under the finger hears about the release too.
                defer { Task { try? await Task.sleep(for: .milliseconds(100)); horizontal = nil } }
                guard horizontal == true, !busy, !dismissed else { return }
                if offset > threshold || value.predictedEndTranslation.width > threshold * 2.2 {
                    withAnimation(Motion.snappy) {
                        offset = 520
                        dismissed = true
                    }
                    keep(after: .milliseconds(220))
                } else {
                    withAnimation(Motion.snappy) { offset = 0 }
                }
            }
    }

    private func keep(after delay: Duration = .zero) {
        hintShown = true
        Task {
            try? await Task.sleep(for: delay)
            await app.coach.keepPlan(offer)
        }
    }

    /// The first offer ever shown peeks right and comes back, once.
    private func nudgeOnce() async {
        guard !hintShown, !reduceMotion else { return }
        try? await Task.sleep(for: .seconds(1.2))
        guard !Task.isCancelled, !hintShown, offset == 0, horizontal == nil else { return }
        hintShown = true
        withAnimation(Motion.snappy) { offset = 44 }
        try? await Task.sleep(for: .milliseconds(300))
        guard horizontal == nil, !dismissed else { return }
        withAnimation(Motion.snappy) { offset = 0 }
    }

    private var detail: String {
        [offer.change + ".", app.coach.recovery?.reason].compactMap { $0 }.joined(separator: " ")
    }
}

extension CoachModel.EasierToday {
    /// What the tap does: "40 minutes instead of 50, at a moderate effort".
    var change: String {
        if suggestion?.ruleId == "W1" { return "Easy movement instead of \(session.title.prefix(1).lowercased() + session.title.dropFirst())" }
        return "\(counted(minutes, "minute")) instead of \(session.targetMinutes), at a moderate effort"
    }
}

// MARK: - A page behind a line

/// A page pushed from a tab: the headline on the tab's blend, and the page
/// below it in ink and grey, like the tabs themselves.
struct ColorPage<Content: View>: View {
    let title: String
    let headline: String
    let detail: String
    @ViewBuilder var content: Content
    @Environment(\.screenColor) private var screen

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Metrics.space1) {
                    Text(headline).font(Typo.largeTitle).accessibilityAddTraits(.isHeader)
                    Text(detail).font(Typo.body)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Metrics.space2)
                .colorTop(screen)
                VStack(alignment: .leading, spacing: Metrics.sectionSpacing) { content }
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.vertical, Metrics.space5)
            }
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(title)
        .colorBar(screen, title: title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - The signs

struct RecoveryView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let coach = app.coach
        if let recovery = coach.recovery {
            ColorPage(title: "This morning", headline: recovery.headline, detail: recovery.countLine) {
                ForEach(recovery.signs.filter { $0.kind != .feel }) { sign in
                    if sign.kind == .sleep, sign.value != nil {
                        NavigationLink { SleepView() } label: {
                            SignRow(sign: sign, sleepGoal: coach.sleepGoal, opens: true).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows your last 14 nights")
                    } else {
                        SignRow(sign: sign, sleepGoal: coach.sleepGoal)
                    }
                }
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("How do you feel?").font(Typo.headline)
                        Spacer(minLength: Metrics.space2)
                        Text("Optional").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    }
                    ChoiceCapsules(options: BodyFeel.allCases, selected: coach.feel, label: \.label) { coach.setFeel($0) }
                }
                Text("The dark band is your own normal range, from your last 60 days. How you feel stays on this phone.")
                    .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                VStack(alignment: .leading, spacing: Metrics.space1) {
                    Text("What it changes").font(Typo.headline)
                    Text(change(recovery)).font(Typo.subhead)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func change(_ recovery: Recovery) -> String {
        if let offer = app.coach.easierToday { return "The coach suggests \(offer.change.prefix(1).lowercased() + offer.change.dropFirst()). You decide on Today." }
        if recovery.isLow { return "Nothing more today. Your plan stays as it is." }
        return "Nothing today. The coach suggests an easier day only when two or more signs are off."
    }
}

/// A sign's name and today's value over its range.
private struct SignRow: View {
    let sign: Recovery.Sign
    let sleepGoal: Int
    var opens = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.space2) {
                Text(name).font(Typo.headline)
                Spacer(minLength: Metrics.space2)
                if let value { Text(value).font(Typo.subhead).monospacedDigit() }
                if opens { Image(systemName: "chevron.right").font(Typo.caption).foregroundStyle(Palette.textSecondary) }
            }
            if let value = sign.value, let low = sign.low, sign.state == .normal || sign.state == .off {
                RangeBar(value: value, low: low, high: sign.high, isOff: sign.state == .off).accessibilityHidden(true)
            }
            HStack(alignment: .firstTextBaseline, spacing: Metrics.space2) {
                Text(verdict)
                Spacer(minLength: Metrics.space2)
                if let usual { Text(usual).monospacedDigit().multilineTextAlignment(.trailing) }
            }
            .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var name: String {
        switch sign.kind {
        case .hrv: "Recovery signal"
        case .restingHeartRate: "Resting heart rate"
        case .sleep: "Sleep"
        case .feel: "How you feel"
        }
    }

    private var value: String? {
        sign.value.map { v in
            switch sign.kind {
            case .hrv: "\(Int(v.rounded())) milliseconds"
            case .restingHeartRate: "\(Int(v.rounded())) beats a minute"
            default: TimeWords.words(minutes: Int(v))
            }
        }
    }

    private var verdict: String {
        switch sign.state {
        case .missing: return sign.kind == .hrv ? "Needs an Apple Watch worn to sleep" : "No reading yet today"
        case .learning(let nights): return "\(nights) of \(FitnessMath.baselineMinNights) nights so far"
        case .normal, .off: break
        }
        let off = sign.state == .off
        switch sign.kind {
        case .hrv: return off ? "Lower than usual" : "Heart rate variability asleep"
        case .restingHeartRate: return off ? "Higher than usual" : "Lower is usually better"
        case .sleep: return off ? "Too short" : (sign.value ?? 0) >= Double(sleepGoal) ? "Goal met" : "Under your goal"
        case .feel: return ""
        }
    }

    private var usual: String? {
        if sign.kind == .sleep { return "Goal \(TimeWords.words(minutes: sleepGoal))" }
        guard let low = sign.low, let high = sign.high else { return nil }
        return "Usually \(Int(low.rounded())) to \(Int(high.rounded()))"
    }
}

/// Where today's value sits against the usual range: a dark band on a grey
/// track, and a dot, hollow when it is outside.
private struct RangeBar: View {
    let value: Double
    let low: Double
    let high: Double?
    let isOff: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private let height: CGFloat = 8
    private let dot: CGFloat = 16

    var body: some View {
        let top = high ?? max(value, low * 1.4)
        let pad = max(top - low, 1) * 0.9
        let from = min(low - pad, value - pad * 0.25), to = max(top + (high == nil ? 0 : pad), value + pad * 0.25)
        GeometryReader { geo in
            let x = { (v: Double) in geo.size.width * CGFloat((v - from) / (to - from)) }
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fill).frame(height: height)
                Capsule().fill(Palette.rest).frame(width: x(top) - x(low), height: height).offset(x: x(low))
                Circle().fill(isOff ? Palette.background : Palette.textPrimary)
                    .overlay(Circle().strokeBorder(Palette.textPrimary, lineWidth: 3))
                    .frame(width: dot, height: dot)
                    .padding(2)
                    .background(Palette.background, in: Circle())
                    .offset(x: x(shown ? value : (low + top) / 2) - dot / 2 - 2)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: dot + 4)
        .onAppear { withAnimation(reduceMotion ? Motion.reduced : Motion.smooth.delay(0.15)) { shown = true } }
    }
}

// MARK: - Sleep

struct SleepView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let sleep = app.coach.sleep
        ColorPage(title: "Sleep", headline: sleep.headline, detail: detail(sleep)) {
            if sleep.nights.contains(where: { $0.asleep != nil }) { SleepChart(nights: sleep.nights) }
            if !sleep.week.isEmpty {
                fact("Goal met", "\(sleep.nightsOnGoal) of \(counted(sleep.week.count, "night"))",
                     sleep.shortfallMinutes == 0 ? "No sleep to catch up on this week."
                         : "\(TimeWords.words(minutes: sleep.shortfallMinutes)) short in total this week.")
            }
            if let spread = sleep.bedtimeSpread {
                fact("Same bedtime", spread < 5 ? "On the dot" : "\(TimeWords.words(minutes: spread)) apart",
                     sleep.isSteady ? "Steady. Within 1 hour is what helps." : "Aim for within 1 hour.")
            }
            VStack(alignment: .leading, spacing: Metrics.space1) {
                Stepper(value: Bindable(app.coach).sleepGoal, in: SleepSummary.goalRange, step: SleepSummary.goalStep) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Sleep goal").font(Typo.headline)
                        Text(TimeWords.words(minutes: sleep.goal)).font(Typo.subhead).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                Text("You choose it. Adults need at least 7 hours.").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
            }
            Text("Deep and dream sleep are not scored, because watches often get them wrong.")
                .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
        }
    }

    private func detail(_ sleep: SleepSummary) -> String {
        guard let average = sleep.averageMinutes else { return "Wear your Watch to sleep and your nights show up here." }
        return "You average \(TimeWords.words(minutes: average)). Your goal is \(TimeWords.words(minutes: sleep.goal))."
    }

    private func fact(_ name: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space1) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.space3) {
                Text(name).font(Typo.headline)
                Spacer(minLength: 0)
                Text(value).font(Typo.body).multilineTextAlignment(.trailing)
            }
            Text(note).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// The last 14 nights as bars from falling asleep to waking up.
private struct SleepChart: View {
    let nights: [SleepSummary.Night]
    @Environment(\.screenColor) private var screen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    private let height: CGFloat = 190
    private let labels: CGFloat = 52

    var body: some View {
        let timed = nights.filter { $0.asleep != nil && $0.awake != nil }
        let from = (timed.compactMap(\.asleep).min() ?? 600) - 30, to = (timed.compactMap(\.awake).max() ?? 1200) + 30
        let y = { (minutes: Double) in height * CGFloat((minutes - from) / (to - from)) }
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Text("Last \(counted(nights.count, "night")), asleep to awake").font(Typo.subhead).foregroundStyle(Palette.textSecondary)
            ZStack(alignment: .topLeading) {
                // Every third hour, counted from noon.
                ForEach(Array(stride(from: 0.0, through: 1440, by: 180)).filter { $0 > from && $0 < to }, id: \.self) { mark in
                    HStack(spacing: Metrics.space2) {
                        Rectangle().fill(Palette.fill).frame(height: 1)
                        Text(clock(mark)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                            .lineLimit(1).minimumScaleFactor(0.7).frame(width: labels, alignment: .trailing)
                    }
                    .frame(height: Metrics.space5)
                    .offset(y: y(mark) - Metrics.space5 / 2)
                }
                HStack(alignment: .top, spacing: Metrics.space2) {
                    ForEach(Array(nights.enumerated()), id: \.element.id) { i, night in
                        ZStack(alignment: .top) {
                            Color.clear
                            if let asleep = night.asleep, let awake = night.awake {
                                RoundedRectangle(cornerRadius: Metrics.space1, style: .continuous)
                                    .fill(color(night))
                                    .frame(height: max(4, (y(awake) - y(asleep)) * (drawn ? 1 : 0.1)))
                                    .offset(y: y(asleep))
                                    .animation(reduceMotion ? Motion.reduced : Motion.draw.delay(Double(i) * 0.03), value: drawn)
                            }
                        }
                    }
                }
                .padding(.trailing, labels + Metrics.space2)
            }
            .frame(height: height)
            HStack(spacing: Metrics.space4) {
                key("Last night", screen.accent)
                key("Goal met", Palette.textSecondary)
                key("Short", Palette.separator)
            }
        }
        .onAppear { drawn = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sleep, last \(counted(nights.count, "night"))")
        .accessibilityValue(nights.map { "\($0.day.weekdayShort()) \(TimeWords.words(minutes: $0.minutes))" }.joined(separator: ", "))
    }

    private func color(_ night: SleepSummary.Night) -> Color {
        night.id == nights.last?.id ? screen.accent : night.metGoal ? Palette.textSecondary : Palette.separator
    }

    private func key(_ text: String, _ color: Color) -> some View {
        HStack(spacing: Metrics.space1) {
            RoundedRectangle(cornerRadius: Metrics.space1, style: .continuous).fill(color).frame(width: Metrics.space3, height: Metrics.space3)
            Text(text).font(Typo.caption).foregroundStyle(Palette.textSecondary)
        }
    }

    /// Minutes after noon as an hour on the clock.
    private func clock(_ minutes: Double) -> String {
        Calendar.current.startOfDay(for: .now).addingTimeInterval((minutes + 720) * 60).formatted(.dateTime.hour())
    }
}
