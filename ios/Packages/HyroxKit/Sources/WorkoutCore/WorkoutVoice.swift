import Foundation

/// How much the guide says during a workout.
public enum VoiceLevel: String, CaseIterable, Codable, Sendable {
    /// Every moment, with how to do a new exercise.
    case full
    /// Only what comes next, when to start and when to stop.
    case key
    case off

    /// Vibration is enough for most people, so the voice is there to turn on.
    public static let standard = VoiceLevel.off

    public var title: String {
        switch self {
        case .full: "Full"
        case .key: "Key Moments"
        case .off: "Off"
        }
    }

    /// For a button that goes through all three.
    public var next: VoiceLevel {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// The words of the guide: one short line for each moment, so a workout can
/// be done without looking. The iPhone and the Watch say the same.
public extension WorkoutClock {
    /// What to say when the step on now begins.
    func startLine(_ level: VoiceLevel) -> String? {
        guard level != .off, !isFinished else { return nil }
        let step = self.step
        let before = current > 0 ? plan.steps[current - 1] : nil
        switch step.kind {
        case .work:
            // A break has already said what this is.
            let announce = before?.isBreak == true ? "Go." : Self.announce(step)
            let isNew = !plan.steps[..<current].contains { $0.kind == .work && $0.part == step.part && $0.title == step.title }
            return Self.join([announce, level == .full && isNew ? step.how : nil])
        case .rest, .recovery, .changeover:
            let done = before?.isBreak == false ? "Done." : nil
            if step.isGetReady { return Self.join([done, step.title.replacingOccurrences(of: "Next: ", with: "Next, ") + "."]) }
            let next = nextExercise.map { "Next, " + Self.announce($0) }
            if step.kind == .changeover { return Self.join([done, next, "Press Go when you're there."]) }
            let time = step.seconds.map { "\(step.title), \(Self.spoken(seconds: $0))." } ?? "\(step.title)."
            // Ten seconds before the end says what comes next. A short rest has no time for that.
            let isShort = (step.seconds ?? 0) < Self.shortestRestWithWarning
            return Self.join([done, time, isShort ? next : nil])
        }
    }

    /// What to say at a cue. Nil for one that is only felt.
    func line(for cue: Cue, _ level: VoiceLevel) -> String? {
        switch (cue, level) {
        case (_, .off): return nil
        case (.restEnding, _):
            guard let next = nextExercise else { return "Ten seconds." }
            // The same exercise again only needs its set.
            let isAgain = plan.steps[..<current].last { !$0.isBreak }?.title == next.title
            return isAgain ? Self.join(["Ten seconds.", next.tag.components(separatedBy: " · ").first.map { $0 + "." }])
                           : "Next, " + Self.announce(next)
        case (.halfway, .full): return "Halfway."
        case (.nudge, .full): return "Take your time. Press Done when you finish."
        default: return nil
        }
    }

    static func finishLine(_ level: VoiceLevel) -> String? { level == .off ? nil : "That's everything. Workout done." }

    private var nextExercise: WorkoutPlan.Step? { plan.steps[(current + 1)...].first { !$0.isBreak } }

    /// "Goblet squat. 30 reps, 16 kilos."
    static func announce(_ step: WorkoutPlan.Step) -> String {
        var dose: [String] = []
        if let seconds = step.seconds {
            dose.append(spoken(seconds: seconds))
        } else if let amount = step.amount {
            dose.append([spoken(distance: amount), step.amountCaption].compactMap { $0 }.joined(separator: " "))
        }
        if let kg = step.loadKg, kg > 0 {
            dose.append("\(String(format: "%g", kg)) kilos" + (step.isWeightEachHand ? " in each hand" : ""))
        }
        return join([step.title + ".", dose.isEmpty ? nil : dose.joined(separator: ", ") + "."]) ?? step.title
    }

    /// "45 seconds", "1 minute 15 seconds".
    static func spoken(seconds: Int) -> String {
        let m = seconds / 60, s = seconds % 60
        return [m > 0 ? "\(m) minute\(m == 1 ? "" : "s")" : nil, s > 0 || m == 0 ? "\(s) second\(s == 1 ? "" : "s")" : nil]
            .compactMap { $0 }.joined(separator: " ")
    }

    /// "500 m" as "500 meters", so it isn't read as a letter.
    private static func spoken(distance: String) -> String {
        if distance.hasSuffix(" km") { return distance.dropLast(3) + (distance == "1 km" ? " kilometer" : " kilometers") }
        if distance.hasSuffix(" m") { return distance.dropLast(2) + " meters" }
        return distance
    }

    private static func join(_ lines: [String?]) -> String? {
        let said = lines.compactMap { $0 }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }
}
