import DesignSystem
import HyroxCore
import SwiftUI

/// Today's snapshot, between the week and the workout: one line about today,
/// how recovered you are, and your likely finish. Each fact is a few words
/// and a bar; a tap opens the details. Progress has everything else.
struct TodaySnapshot: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let plan: PlanTree
    let days: [DayPlan]
    @State private var showSigns = false
    @State private var enteringTime = false

    private var restDay: Bool { days.first(where: \.isToday)?.kind == .rest }

    var body: some View {
        let recovery = app.coach.recovery
        let finish = finishFact
        let facts = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.space3))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: Metrics.space5))
        VStack(alignment: .leading, spacing: Metrics.space3) {
            VStack(alignment: .leading, spacing: Metrics.space1) {
                if let line = TodayLine.line(context(recovery)) {
                    Text(line).font(Typo.headline).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("todayLine")
                }
                if hasRecoveryFact(recovery) || finish != nil {
                    facts {
                        if let recovery {
                            recoveryFact(recovery)
                        } else if app.health.canConnect {
                            Fact(title: "Connect Apple Health", isAction: true, label: "Connect Apple Health to see how you recover") {
                                FillBar(fraction: 0)
                            } action: {
                                Task { await app.connectHealth() }
                            }
                        }
                        finish
                    }
                }
            }
            if let offer = app.coach.easierToday { EasierTodayOffer(offer: offer) }
        }
        .animation(Motion.smooth, value: app.coach.easierToday)
        .animation(Motion.smooth, value: recovery == nil)
        .navigationDestination(isPresented: $showSigns) { RecoveryView() }
        .sheet(isPresented: $enteringTime) { FiveKSheet(current: plan.benchmarks?.fiveKmS) }
    }

    private func hasRecoveryFact(_ recovery: Recovery?) -> Bool { recovery != nil || app.health.canConnect }

    // MARK: Recovery

    private func recoveryFact(_ recovery: Recovery) -> some View {
        let normal = recovery.judged.count - recovery.off.count
        let title: String, detail: String?
        if recovery.isKnown {
            title = recovery.isLow ? "Not fully recovered" : recovery.off.isEmpty ? "Recovered" : "Mostly recovered"
            detail = recovery.off.isEmpty ? "\(normal) of \(recovery.judged.count) normal" : nil
        } else if let nights = recovery.nightsLearned {
            title = "Recovery"
            detail = "night \(nights) of \(FitnessMath.baselineMinNights)"
        } else {
            title = "Recovery"
            detail = "no reading yet"
        }
        return Fact(title: title, detail: detail, label: "\(recovery.headline(restDay: restDay)) \(recovery.countLine)",
                    hint: "Shows each body sign") {
            if recovery.isKnown {
                SignsBar(marks: recovery.marks)
            } else {
                FillBar(fraction: Double(recovery.nightsLearned ?? 0) / Double(FitnessMath.baselineMinNights))
            }
        } action: {
            showSigns = true
        }
        .accessibilityIdentifier("recoveryLine")
    }

    // MARK: Finish time

    /// The likely finish against the goal. Before there is one, a race asks
    /// for a 5 km time and a plan without a race counts the week's workouts.
    private var finishFact: Fact<FillBar>? {
        let goal = plan.goal?.targetSeconds
        if let predicted = plan.prediction?.totalSeconds {
            let time = RaceTime.format(predicted)
            return Fact(title: time, detail: goal.map { "goal \(RaceTime.format($0))" } ?? "likely finish",
                        label: "Likely finish \(time)" + (goal.map { ", goal \(RaceTime.format($0))" } ?? ""), hint: "Opens Progress") {
                FillBar(fraction: goal.map { FitnessMath.finishFraction(predicted: predicted, goal: $0) } ?? 0)
            } action: {
                app.tab = .progress
            }
        }
        if plan.goal?.raceDate != nil {
            return Fact(title: "Add a 5 km time", isAction: true, label: "Add a 5 km time to see your likely finish") {
                FillBar(fraction: 0)
            } action: {
                enteringTime = true
            }
        }
        let week = context(nil)
        guard week.planned > 0 else { return nil }
        return Fact(title: "\(week.done) of \(week.planned)", detail: "workouts done", label: "\(week.done) of \(week.planned) workouts done this week",
                    hint: "Opens Progress") {
            FillBar(fraction: Double(week.done) / Double(week.planned))
        } action: {
            app.tab = .progress
        }
    }

    // MARK: The week

    private func context(_ recovery: Recovery?) -> TodayLine.Context {
        TodayLine.Context(days: days, isFirst: app.plans.history.isEmpty && app.plans.pendingLogs.isEmpty,
                          isLow: recovery?.isLow ?? false, daysToRace: app.plans.today?.plan?.daysToRace)
    }
}

extension TodayLine.Context {
    /// Counts the week's workouts. Skipped ones and rest days don't count.
    init(days: [DayPlan], isFirst: Bool = false, isLow: Bool = false, daysToRace: Int? = nil) {
        func open(_ s: DaySession) -> Bool { s.status == nil && s.kind != .rest }
        let sessions = days.flatMap(\.sessions).filter { $0.kind != .rest && !$0.isSkipped }
        let done = sessions.filter { $0.status != nil }.count
        self.init(done: done, planned: sessions.count, today: days.first(where: \.isToday)?.sessions.filter(open).count ?? 0,
                  missed: days.filter { $0.isPast && $0.sessions.contains(where: open) }
                      .map { LocalDay(iso: $0.id)?.date().formatted(.dateTime.weekday(.wide)) ?? $0.name },
                  isFirst: isFirst && done == 0, isLow: isLow, daysToRace: daysToRace)
    }
}

/// A few words with a bar under them, tapped as one.
struct Fact<Bar: View>: View {
    let title: String
    var detail: String? = nil
    /// Something to set up, so its words take the tab's colour.
    var isAction = false
    /// Read aloud in place of the short words and the bar.
    let label: String
    var hint = ""
    @ViewBuilder let bar: Bar
    let action: () -> Void
    @Environment(\.screenColor) private var screen

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Metrics.space1) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.space1) {
                    Text(title).font(Typo.headline).foregroundStyle(isAction ? screen.amount : Palette.textPrimary)
                    if let detail { Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary) }
                }
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                bar.frame(height: Metrics.space3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Easy to hit without taking more room.
            .contentShape(Rectangle().inset(by: -Metrics.space2))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
    }
}

/// How far along something is, in the tab's blend.
struct FillBar: View {
    let fraction: Double
    @Environment(\.screenColor) private var screen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fill)
                if fraction > 0 {
                    Capsule().fill(screen.top)
                        .frame(width: max(Metrics.space2, geo.size.width * (drawn ? min(1, fraction) : 0)))
                }
            }
            .frame(height: Metrics.space2)
            .frame(maxHeight: .infinity)
        }
        .onAppear { withAnimation(reduceMotion ? Motion.reduced : Motion.draw.delay(0.15)) { drawn = true } }
        .accessibilityHidden(true)
    }
}

/// All body signs on one bar. The darker middle is your own normal range for
/// each of them; a dot outside it is off and takes the tab's colour.
struct SignsBar: View {
    let marks: [Recovery.Mark]
    @Environment(\.screenColor) private var screen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private let dot = Metrics.space3

    var body: some View {
        GeometryReader { geo in
            let band = Recovery.normalBand
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fill).frame(height: Metrics.space2)
                Rectangle().fill(Palette.separator)
                    .frame(width: geo.size.width * (band.upperBound - band.lowerBound), height: Metrics.space2)
                    .offset(x: geo.size.width * band.lowerBound)
                ForEach(marks) { mark in
                    Circle().fill(mark.isOff ? screen.amount : Palette.textPrimary)
                        .overlay(Circle().stroke(Palette.background, lineWidth: 1.5))
                        .frame(width: dot, height: dot)
                        .offset(x: geo.size.width * (shown ? mark.position : 0.5) - dot / 2)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear { withAnimation(reduceMotion ? Motion.reduced : Motion.smooth.delay(0.15)) { shown = true } }
        .accessibilityHidden(true)
    }
}
