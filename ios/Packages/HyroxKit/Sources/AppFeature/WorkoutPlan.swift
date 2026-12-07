import Foundation
import HyroxCore

/// What "Start Workout" runs: every rep, recovery and rest of the session as
/// its own timed step, in order.
///
/// - A block done in rounds or sets ("Jog 8 x 1 min") becomes one step per rep.
/// - Recovery the plan writes between reps ("Walk 90 s after each jog") becomes
///   its own step after every rep but the last.
/// - Strength sets with no written rest get `setRestSeconds` between sets.
///   Running reps never get rest the plan didn't write.
/// - A `changeRestSeconds` rest sits between two different exercises.
struct WorkoutPlan: Identifiable {
    struct Step: Identifiable, Hashable {
        enum Kind: Hashable {
            /// The exercise itself.
            case work
            /// Recovery between reps of one exercise, as the plan wrote it.
            case recovery
            /// The breather between two exercises, or between strength sets.
            case rest
        }

        var id: Int
        var kind: Kind
        /// The exercise this step belongs to (0-based): one progress segment each.
        var part: Int
        /// Small tag above the ring ("Round 3 of 8", "Set 2 of 3", "Rest").
        var tag: String
        var title: String
        var detail: String
        /// Planned length. Fills the ring, and the step moves on by itself at 0.
        var seconds: Int?
        /// What to do when there's no clock: "10" over "reps", "1 km" over "distance".
        var amount: String?
        var amountCaption: String?
        var isEasy: Bool

        var isBreak: Bool { kind != .work }
    }

    /// One exercise of the session, before it's split into reps.
    struct Part: Equatable {
        var label: String
        var exerciseId: String?
        var sets: Int?
        var reps: Int?
        var distanceM: Int?
        var durationS: Int?
        var loadKg: Double?
        var targetPaceSKm: Int?
        var targetRpe: Int?
        var notes: String?

        init(label: String, exerciseId: String? = nil, sets: Int? = nil, reps: Int? = nil, distanceM: Int? = nil,
             durationS: Int? = nil, loadKg: Double? = nil, targetPaceSKm: Int? = nil, targetRpe: Int? = nil,
             notes: String? = nil) {
            self.label = label
            self.exerciseId = exerciseId
            self.sets = sets
            self.reps = reps
            self.distanceM = distanceM
            self.durationS = durationS
            self.loadKg = loadKg
            self.targetPaceSKm = targetPaceSKm
            self.targetRpe = targetRpe
            self.notes = notes
        }

        init(_ b: PlanBlock) {
            self.init(label: b.label, exerciseId: b.exerciseId, sets: b.sets, reps: b.reps, distanceM: b.distanceM,
                      durationS: b.durationS, loadKg: b.loadKg, targetPaceSKm: b.targetPaceSKm,
                      targetRpe: b.targetRpe, notes: b.notes)
        }
    }

    /// Recovery between reps, read from a block's notes.
    struct Recovery: Equatable {
        var title: String
        var seconds: Int
    }

    /// The breather whenever the exercise changes.
    static let changeRestSeconds = 30
    /// Rest between strength sets when the plan doesn't say.
    static let setRestSeconds = 60

    var id: String
    var title: String
    var kind: TrainingKind
    var targetMinutes: Int
    /// Exercise names, one per progress segment.
    var parts: [String]
    var steps: [Step]
    /// The planned session the workout is logged against. Nil for the sample plan.
    var session: PlannedSession?

    init(session: PlannedSession) {
        id = session.id.uuidString
        title = session.title
        kind = session.kind
        targetMinutes = session.targetMinutes
        self.session = session
        var parts = session.blocks.sorted { $0.position < $1.position }.map(Part.init)
        if parts.isEmpty {
            parts = [Part(label: session.title, durationS: session.targetMinutes > 0 ? session.targetMinutes * 60 : nil)]
        }
        self.parts = parts.map(\.label)
        steps = Self.steps(for: parts)
    }

    init(sample: SamplePlan.Session) {
        id = "sample-\(sample.id)"
        title = sample.title
        kind = sample.kind
        targetMinutes = sample.minutes
        session = nil
        let parts = [
            Part(label: "Warm-up", durationS: 600, notes: "Easy jog, leg swings, 2 build-ups"),
            Part(label: sample.title, durationS: max(sample.minutes - 20, 10) * 60, notes: sample.detail),
            Part(label: "Cool-down", durationS: 600, notes: "Walk, then stretch hips and calves"),
        ]
        self.parts = parts.map(\.label)
        steps = Self.steps(for: parts)
    }

    // MARK: Building the steps

    static func steps(for parts: [Part]) -> [Step] {
        var steps: [Step] = []
        func add(_ kind: Step.Kind, _ part: Int, tag: String, title: String, detail: String, seconds: Int?,
                 amount: String? = nil, caption: String? = nil, easy: Bool) {
            steps.append(Step(id: steps.count, kind: kind, part: part, tag: tag, title: title, detail: detail,
                              seconds: seconds, amount: amount, amountCaption: caption, isEasy: easy))
        }

        for (i, p) in parts.enumerated() {
            if i > 0 {
                add(.rest, i, tag: "Rest", title: "Breathe",
                    detail: "Shake it out and get ready for \(p.label.lowercased()).",
                    seconds: changeRestSeconds, easy: true)
            }
            let sets = max(1, p.sets ?? 1)
            let easy = isEasy(p.label)
            let cardio = isCardio(p)
            let (recovery, notes) = splitRecovery(p.notes)
            let between: Recovery? = sets > 1
                ? recovery ?? (cardio ? nil : Recovery(title: "Rest", seconds: setRestSeconds))
                : nil
            let (amount, caption) = Self.amount(p)
            let detail = [repDetail(p), PlainWords.clean(notes)].filter { !$0.isEmpty }.joined(separator: ". ")

            for k in 1...sets {
                let tag = sets > 1 ? "\(cardio ? "Round" : "Set") \(k) of \(sets)" : "Part \(i + 1) of \(parts.count)"
                add(.work, i, tag: tag, title: p.label, detail: detail, seconds: p.durationS,
                    amount: p.durationS == nil ? amount : nil, caption: p.durationS == nil ? caption : nil, easy: easy)
                if k < sets, let between {
                    let what = cardio ? "round" : "set"
                    add(between.title == "Rest" ? .rest : .recovery, i,
                        tag: "\(between.title == "Rest" ? "Rest" : "Recovery") \(k) of \(sets - 1)",
                        title: between.title,
                        detail: "Then \(what) \(k + 1) of \(sets).",
                        seconds: between.seconds, easy: true)
                }
            }
        }
        return steps
    }

    /// One rep's dose, without the clock or count (those sit in the ring):
    /// "at 5:30 per km", "16 kg · effort 7 of 10", "1 km · effort 4 of 10".
    static func repDetail(_ p: Part) -> String {
        var parts: [String] = []
        if p.durationS != nil, let m = p.distanceM { parts.append(distance(m)) }
        if p.durationS != nil, let r = p.reps { parts.append("\(r) reps") }
        if let pace = p.targetPaceSKm { parts.append("at \(Pace.format(pace)) per km") }
        if let kg = p.loadKg, kg > 0 { parts.append(String(format: "%g kg", kg)) }
        if let rpe = p.targetRpe, p.targetPaceSKm == nil { parts.append(Effort.label(rpe)) }
        return parts.joined(separator: " · ")
    }

    /// The ring's text for a step without a clock.
    static func amount(_ p: Part) -> (String?, String?) {
        if let reps = p.reps { return ("\(reps)", reps == 1 ? "rep" : "reps") }
        if let m = p.distanceM { return (distance(m), "distance") }
        return (nil, nil)
    }

    static func distance(_ m: Int) -> String {
        m >= 1000 && m % 100 == 0 ? String(format: "%g km", Double(m) / 1000) : "\(m) m"
    }

    /// Running-type work: its reps only get the recovery the plan wrote.
    static func isCardio(_ p: Part) -> Bool {
        if let id = p.exerciseId?.lowercased(),
           ["run", "row", "skierg", "ski", "bike", "walk"].contains(where: { id == $0 || id.hasPrefix($0 + "_") }) {
            return true
        }
        // Whole words, so "crunches" isn't a run and "rows" with dumbbells is
        // only a row when nothing says it's strength.
        let words = p.label.lowercased().split { !$0.isLetter }.map(String.init)
        let cardio = ["jog", "jogging", "run", "runs", "running", "walk", "walking", "row", "rowing", "ski",
                      "skierg", "bike", "spin", "km", "repeats"]
        return words.contains(where: cardio.contains) && p.reps == nil
    }

    static func isEasy(_ label: String) -> Bool {
        let l = label.lowercased()
        return l.contains("warm") || l.contains("cool") || l.contains("mobility")
    }

    // MARK: Reading recovery from notes

    /// Splits block notes into the recovery between reps and the rest of the
    /// text. "Walk 90 s after each jog. Talk-test pace." gives Walk 90 s and
    /// "Talk-test pace".
    static func splitRecovery(_ notes: String?) -> (Recovery?, String) {
        let sentences = Self.sentences(notes ?? "")
        for (i, s) in sentences.enumerated() {
            if let r = recovery(in: s) {
                var rest = sentences
                rest.remove(at: i)
                return (r, rest.joined(separator: ". "))
            }
        }
        return (nil, sentences.joined(separator: ". "))
    }

    static func sentences(_ text: String) -> [String] {
        // Split on a full stop that ends a sentence, not the one in "1.5 km".
        guard let re = try? NSRegularExpression(pattern: #"\.(\s+|$)"#) else { return [text] }
        let ns = text as NSString
        var out: [String] = []
        var start = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: start, length: m.range.location - start)))
            start = m.range.location + m.range.length
        }
        if start < ns.length { out.append(ns.substring(from: start)) }
        return out.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// "Walk 90 s after each jog", "2 min easy jog between", "Rest 60 s
    /// between sets", "Recover 1 min". Nil for anything else, such as "Walk
    /// for a minute if you need to".
    static func recovery(in sentence: String) -> Recovery? {
        let l = sentence.lowercased()
        guard ["after each", "between", "rest", "recover"].contains(where: l.contains),
              let seconds = seconds(in: l) else { return nil }
        let title = l.contains("walk") ? "Walk" : l.contains("jog") ? "Easy jog" : "Rest"
        return Recovery(title: title, seconds: min(max(seconds, 5), 900))
    }

    /// The first time in a sentence, in seconds: "90 s" 90, "2 min" 120,
    /// "60-90 s" 60, "a minute" 60.
    static func seconds(in text: String) -> Int? {
        let pattern = #"(\d+(?:\.\d+)?)\s*(?:(?:-|–|to)\s*\d+(?:\.\d+)?\s*)?(seconds|second|secs|sec|s|minutes|minute|mins|min)\b"# // fixed art: parser pattern, not copy
        if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let nr = Range(m.range(at: 1), in: text), let ur = Range(m.range(at: 2), in: text),
           let n = Double(text[nr]) {
            return Int((text[ur].lowercased().hasPrefix("m") ? n * 60 : n).rounded())
        }
        let l = text.lowercased()
        if l.contains("a minute") || l.contains("one minute") { return 60 }
        return nil
    }
}
