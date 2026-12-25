import Foundation
import HyroxCore

/// Whether the heart is working as hard as a steady effort asks for, in plain
/// words. Heart rate follows the body late, so it only guides efforts of three
/// minutes or more, and only speaks up after a while outside the range.
public struct EffortGuide: Equatable, Sendable {
    public enum Drift: Equatable, Sendable {
        case tooHard, tooEasy, back
    }

    /// Shorter than this, the heart hasn't caught up before it's over.
    static let shortest = 180
    /// Time to settle at the start of the effort.
    static let settle: TimeInterval = 120
    /// Time outside the range before saying so. A starting point to test.
    static let patience: TimeInterval = 20
    /// The least time between two reminders.
    static let quiet: TimeInterval = 90

    public let level: Int
    /// The part of the most the heart can do that fits the effort.
    public let range: ClosedRange<Double>
    private var outsideSince: Date?
    private var remindedAt: Date?
    private var isReminded = false

    /// Nil for a step that heart rate can't guide.
    public init?(_ step: WorkoutPlan.Step) {
        guard step.kind == .work, step.exerciseID == "run", let level = step.effort, let seconds = step.seconds,
              seconds >= Self.shortest else { return nil }
        self.level = level
        range = switch level {
        case ...2: 0...0.6
        // Slower than easy is still easy.
        case 3...4: 0...0.7
        case 5...6: 0.7...0.8
        case 7...8: 0.8...0.92
        default: 0.88...1
        }
    }

    private static let floor = 0.45

    /// Where a share of the most the heart can do sits on the bar, 0 to 1.
    public static func place(_ share: Double) -> Double { min(1, max(0, (share - floor) / (1 - floor))) }
    public var band: ClosedRange<Double> { Self.place(range.lowerBound)...Self.place(range.upperBound) }

    public func words(rate: Double, max: Int) -> String {
        let share = rate / Double(Swift.max(max, 1))
        if share > range.upperBound { return "Ease off a little" }
        if share < range.lowerBound { return "Pick it up a little" }
        return "\(Effort.word(level)), right where it should be"
    }

    /// Call with every heart rate. Something to say, or nil.
    public mutating func update(rate: Double, max: Int, spent: TimeInterval, now: Date) -> Drift? {
        guard spent >= Self.settle else { return nil }
        let share = rate / Double(Swift.max(max, 1))
        guard !range.contains(share) else {
            outsideSince = nil
            defer { isReminded = false }
            return isReminded ? .back : nil
        }
        let since = outsideSince ?? now
        outsideSince = since
        guard now.timeIntervalSince(since) >= Self.patience,
              remindedAt.map({ now.timeIntervalSince($0) >= Self.quiet }) ?? true else { return nil }
        remindedAt = now
        isReminded = true
        return share > range.upperBound ? .tooHard : .tooEasy
    }
}

public extension EffortGuide.Drift {
    var line: String {
        switch self {
        case .tooHard: "Ease off a little."
        case .tooEasy: "Pick it up a little."
        case .back: "That's it, stay here."
        }
    }
}
