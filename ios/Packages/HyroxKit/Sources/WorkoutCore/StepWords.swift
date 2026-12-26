import Foundation

/// What a step says on a screen: the iPhone, the lock screen and the Watch
/// use the same words.
public struct StepWords: Equatable, Sendable {
    /// What to do now. In a rest, what comes next.
    public var title: String
    /// "Set 1 of 3 · 16 kg".
    public var dose: String
    /// One line on how to do it. Empty when there is nothing to add.
    public var cue: String
    /// Under the big number: "reps each side", "left", "so far".
    public var caption: String
    /// The button that moves on.
    public var action: String
    /// The move to picture (MoveFigure id).
    public var figure: String?
}

public extension WorkoutPlan {
    func words(at index: Int) -> StepWords {
        let step = steps[index]
        let next = steps[index...].first { !$0.isBreak }
        let isLast = index == steps.count - 1
        // A walk between runs shows someone walking. A rest shows what's next.
        let figure = step.kind == .recovery && step.title == "Walk" ? "slow_walk" : next?.moveID ?? next?.exerciseID

        guard step.isBreak else {
            let caption = step.seconds != nil ? "left" : step.amount == nil ? "at your pace" : step.amountCaption ?? ""
            let how = step.how.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
            return StepWords(title: step.title, dose: Self.line(step.tag, step.numbers),
                             cue: step.moveID != nil ? step.detail : step.note ?? how ?? "", caption: caption,
                             action: isLast ? "Finish" : step.seconds == nil ? "Done" : "Skip", figure: figure)
        }
        // "Next: Calf stretch", "Swap sides": the pause already says it.
        if step.isGetReady || step.kind == .recovery || next == nil {
            return StepWords(title: step.title, dose: step.detail, cue: "", caption: "left",
                             action: isLast ? "Finish" : "Skip", figure: figure)
        }
        let isAgain = steps[..<index].last { !$0.isBreak }?.title == next?.title
        let place = next?.tag.components(separatedBy: " · ").first.map { $0.prefix(1).lowercased() + $0.dropFirst() }
        return StepWords(title: "Next: " + (isAgain ? place ?? "" : next?.title ?? ""),
                         dose: Self.line(isAgain ? next?.title : nil, next?.howMuch, next?.numbers), cue: "",
                         caption: step.kind == .changeover ? "so far" : "of rest left",
                         action: step.kind == .changeover ? "Go" : "I’m Ready", figure: figure)
    }

    private static func line(_ parts: String?...) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

public extension WorkoutPlan.Step {
    /// "30 reps each side", "500 m", "0:45".
    var howMuch: String? {
        seconds.map { WorkoutClock.text(TimeInterval($0)) }
            ?? amount.map { a in amountCaption.map { "\(a) \($0)" } ?? a }
    }
}
