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
/// - Simulations and run-and-station sessions have no such rest: the time
///   between a run and a station is an open changeover, as in a race.
/// - A warm-up or cool-down runs its moves one by one, each side of a hold
///   on its own clock, with a few seconds to change position.
/// - "1 km after each station" runs alternate with the stations above them.
///
/// Shared by the iPhone and the Watch app, so it only needs HyroxCore.
public struct WorkoutPlan: Identifiable, Codable, Sendable {
    public struct Step: Identifiable, Hashable, Codable, Sendable {
        public enum Kind: String, Hashable, Codable, Sendable {
            /// The exercise itself.
            case work
            /// Recovery between reps of one exercise, as the plan wrote it.
            case recovery
            /// The breather between two exercises, or between strength sets.
            case rest
            /// Getting from a run to a station or back (the roxzone): timed
            /// upwards, until the person starts the next exercise.
            case changeover
        }

        public var id: Int
        public var kind: Kind
        /// The exercise this step belongs to (0-based): one progress segment each.
        public var part: Int
        /// Small tag above the ring ("Round 3 of 8", "Set 2 of 3", "Rest").
        public var tag: String
        public var title: String
        public var detail: String
        /// Planned length. Fills the ring, and the step moves on by itself at 0.
        public var seconds: Int?
        /// What to do when there's no clock: "10" over "reps", "1 km" on its own.
        public var amount: String?
        public var amountCaption: String?
        public var isEasy: Bool

        /// The rep, set or round this is, from 1. Nil when there's only one.
        public var round: Int?
        /// The warm-up or cool-down move this step is (PrepMove id), for its figure.
        public var moveID: String?
        /// The numbers in `detail` ("16 kg", "at 5:30 per km") and the coach's
        /// own words, apart.
        public var numbers: String?
        public var note: String?
        /// How hard it should be, 1 to 10, when the plan says.
        public var effort: Int?
        /// What the plan asked for, saved with the step's time.
        var dose = Dose()

        /// The exercise in the catalog (MoveLibrary id), when it is one.
        public var exerciseID: String? { dose.exerciseId }

        /// Reps the plan asked for. Nil for anything that isn't counted and saved.
        public var plannedReps: Int? { kind == .work ? dose.reps : nil }
        public var loadKg: Double? { dose.loadKg }

        public var isWeightEachHand: Bool { MoveLibrary.entry(exerciseID)?.weightEachHand == true }

        /// One line on how to do it. An easy run gets the talk test, which
        /// works without a heart rate.
        public var how: String? {
            guard kind == .work else { return nil }
            if exerciseID == "run", let effort, effort <= 4 { return "You should be able to talk in full sentences." }
            return (moveID.flatMap { PrepMove.move($0)?.summary } ?? MoveLibrary.entry(exerciseID)?.summary).map { $0 + "." }
        }

        public var isBreak: Bool { kind != .work }
        /// The few seconds to change position between moves or sides.
        public var isGetReady: Bool { kind == .rest && tag == Self.getReady }
        static let getReady = "Get ready"
        /// Whether the step counts as doing its exercise (work, or the
        /// recovery written into it).
        public var isPartOfExercise: Bool { kind == .work || kind == .recovery }
    }

    /// The planned work of one step, as the server stores it.
    struct Dose: Hashable, Codable, Sendable {
        var blockId: UUID?
        var exerciseId: String?
        var reps: Int?
        var distanceM: Int?
        var loadKg: Double?
    }

    /// One exercise of the session, before it's split into reps.
    struct Part: Equatable {
        var blockId: UUID?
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
        /// A warm-up or cool-down's moves. Empty for one exercise.
        var moves: [PrepStep] = []

        init(label: String, exerciseId: String? = nil, sets: Int? = nil, reps: Int? = nil, distanceM: Int? = nil,
             durationS: Int? = nil, loadKg: Double? = nil, targetPaceSKm: Int? = nil, targetRpe: Int? = nil,
             notes: String? = nil, blockId: UUID? = nil) {
            self.blockId = blockId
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
                      targetRpe: b.targetRpe, notes: b.notes, blockId: b.id)
        }
    }

    /// Recovery between reps, read from a block's notes.
    public struct Recovery: Equatable, Sendable {
        /// "Rest", "Walk" or "Easy jog".
        public var title: String
        public var seconds: Int
    }

    /// The breather whenever the exercise changes.
    public static let changeRestSeconds = 30
    /// Rest between strength sets when the plan doesn't say.
    public static let setRestSeconds = 75

    public var id: String
    public var title: String
    public var kind: TrainingKind
    public var targetMinutes: Int
    /// Exercise names, one per progress segment.
    public var parts: [String]
    public var steps: [Step]
    /// The planned session the workout is logged against. Nil for the sample plan.
    public var session: PlannedSession?

    public init(session: PlannedSession) {
        id = session.id.uuidString
        title = session.title
        kind = session.kind
        targetMinutes = session.targetMinutes
        self.session = session
        var parts = session.blocks.sorted { $0.position < $1.position }.map { block in
            var part = Part(block)
            part.moves = PrepRoutine.steps(for: block, in: session)
            return part
        }
        if parts.isEmpty {
            parts = [Part(label: session.title, durationS: session.targetMinutes > 0 ? session.targetMinutes * 60 : nil)]
        }
        self.parts = parts.map(\.label)
        steps = Self.steps(for: parts, raceLike: Self.raceLikeTypes.contains(session.type))
    }

    public init(sample: SamplePlan.Session) {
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

    /// Session types that flow like a race: no rest between exercises.
    static let raceLikeTypes: Set<String> = ["hyrox_sim", "compromised_run"]

    static func steps(for parts: [Part], raceLike: Bool = false) -> [Step] {
        var steps: [Step] = []
        /// The gap before an exercise: a changeover inside race-like work, else a rest.
        func gap(before i: Int, changeover: Bool) {
            let p = parts[i]
            if changeover {
                steps.append(Step(id: steps.count, kind: .changeover, part: i, tag: "Changeover", title: "Changeover",
                                  detail: "Go straight to \(p.label.lowercasedFirst).", seconds: nil,
                                  amount: "Go", amountCaption: "when you're there", isEasy: true,
                                  dose: Dose(blockId: p.blockId)))
            } else {
                steps.append(Step(id: steps.count, kind: .rest, part: i, tag: "Rest", title: "Rest",
                                  detail: "Shake it out and get ready \(!p.moves.isEmpty && p.label.lowercased().contains("cool") ? "to cool down" : "for \(p.label.lowercased())").",
                                  seconds: changeRestSeconds, isEasy: true))
            }
        }
        func work(_ i: Int, round: Int, of rounds: Int, notes: String = "") {
            let p = parts[i]
            let numbers = repDetail(p), note = PlainWords.clean(notes)
            let detail = [numbers, note].filter { !$0.isEmpty }.joined(separator: ". ")
            let (amount, caption) = Self.amount(p)
            let tag = rounds > 1 ? "\(isCardio(p) || p.sets == nil ? "Round" : "Set") \(round) of \(rounds)"
                                 : "Part \(i + 1) of \(parts.count)"
            // A hold done on each side runs the clock once for each.
            let sides = p.durationS != nil && isEachSide(p) ? 2 : 1
            for side in 1...sides {
                if side > 1 {
                    steps.append(Step(id: steps.count, kind: .rest, part: i, tag: Step.getReady, title: "Swap sides",
                                      detail: p.label, seconds: PrepRoutine.swapSeconds, isEasy: true))
                }
                steps.append(Step(id: steps.count, kind: .work, part: i,
                                  tag: sides > 1 ? "\(tag) · Side \(side) of 2" : tag, title: p.label, detail: detail,
                                  seconds: p.durationS, amount: p.durationS == nil ? amount : nil,
                                  amountCaption: p.durationS == nil ? caption : nil, isEasy: isEasy(p.label),
                                  round: rounds > 1 ? round : nil, numbers: numbers.isEmpty ? nil : numbers,
                                  note: note.isEmpty ? nil : note, effort: p.targetRpe,
                                  dose: Dose(blockId: p.blockId, exerciseId: p.exerciseId, reps: p.reps,
                                             distanceM: p.distanceM, loadKg: p.loadKg)))
            }
        }

        var last: Int?
        for unit in units(of: parts) {
            let first = unit.stations.first ?? unit.main
            if let last {
                gap(before: first, changeover: raceLike && !isEasy(parts[last].label) && !isEasy(parts[first].label))
            }
            last = unit.main
            let p = parts[unit.main]
            if !p.moves.isEmpty {
                steps += moveSteps(p, part: unit.main, firstID: steps.count)
                continue
            }
            let sets = max(1, p.sets ?? 1)

            // Stations and runs in turn: station, run, next station, run.
            if !unit.stations.isEmpty {
                for k in 1...sets {
                    if k > 1 { gap(before: unit.stations[(k - 1) % unit.stations.count], changeover: true) }
                    let station = unit.stations[(k - 1) % unit.stations.count]
                    work(station, round: k, of: sets, notes: parts[station].notes ?? "")
                    gap(before: unit.main, changeover: true)
                    work(unit.main, round: k, of: sets)
                }
                continue
            }

            let cardio = isCardio(p)
            let (recovery, notes) = splitRecovery(p.notes)
            let between: Recovery? = sets > 1
                ? recovery ?? (cardio ? nil : Recovery(title: "Rest", seconds: setRestSeconds))
                : nil
            for k in 1...sets {
                work(unit.main, round: k, of: sets, notes: notes)
                if k < sets, let between {
                    let isRest = between.title == "Rest"
                    steps.append(Step(id: steps.count, kind: isRest ? .rest : .recovery, part: unit.main,
                                      tag: "\(isRest ? "Rest" : "Recovery") \(k) of \(sets - 1)", title: between.title,
                                      detail: "Then \(cardio ? "round" : "set") \(k + 1) of \(sets).",
                                      seconds: between.seconds, isEasy: true))
                }
            }
        }
        return steps
    }

    /// A warm-up or cool-down, move by move. Counted moves wait for Next;
    /// holds run on the clock, one side at a time.
    static func moveSteps(_ p: Part, part: Int, firstID: Int) -> [Step] {
        var out: [Step] = []
        func ready(_ title: String, _ detail: String, _ seconds: Int) {
            out.append(Step(id: firstID + out.count, kind: .rest, part: part, tag: Step.getReady, title: title,
                            detail: detail, seconds: seconds, isEasy: true))
        }
        for (n, step) in p.moves.enumerated() {
            let move = step.move
            let tag = "Move \(n + 1) of \(p.moves.count)"
            var how = move.steps.joined(separator: ". ")
            // A hold swaps sides on its own step, so its steps don't ask for it.
            if step.seconds != nil {
                how = how.replacingOccurrences(of: ", then swap[^.]*", with: "", options: .regularExpression)
            }
            // A counted move is followed by Next, so only a hold needs the pause.
            if n > 0, step.seconds != nil { ready("Next: \(move.name)", move.summary, PrepRoutine.changeSeconds) }
            // Holds go side by side; counted moves show "10 each side" at once.
            let turns = step.seconds == nil ? step.sets : step.rounds
            for turn in 1...max(1, turns) {
                // Otherwise the same move twice in a row looks stuck.
                let turnsEachRound = step.seconds == nil ? 1 : step.rounds / max(1, step.sets)
                var place = tag
                if step.sets > 1 { place += " · Round \((turn - 1) / turnsEachRound + 1) of \(step.sets)" }
                if turnsEachRound > 1 { place += " · \(step.eachSide ? "Side" : "Way") \((turn - 1) % turnsEachRound + 1) of \(turnsEachRound)" }
                if turn > 1, step.seconds != nil {
                    ready(step.eachSide ? "Swap sides" : "Once more", move.name, PrepRoutine.swapSeconds)
                }
                let caption = "reps" + (step.eachSide ? " each side" : step.eachWay ? " each way" : "")
                out.append(Step(id: firstID + out.count, kind: .work, part: part, tag: place, title: move.name, detail: how,
                                seconds: step.seconds, amount: step.reps.map { "\($0)" },
                                amountCaption: step.reps == nil ? nil : caption, isEasy: true,
                                round: turns > 1 ? turn : nil, moveID: move.id, dose: Dose(blockId: p.blockId)))
            }
        }
        return out
    }

    /// One exercise done on its own, or a run done after each of the
    /// `stations` listed before it.
    struct Unit: Equatable {
        var stations: [Int] = []
        var main: Int
    }

    /// Pairs "1 km after each station" with the stations above it. A block
    /// list that doesn't fit (sets on the stations, or fewer runs than
    /// stations) stays in the order written, so nothing is ever dropped.
    static func units(of parts: [Part]) -> [Unit] {
        var units: [Unit] = []
        for (i, p) in parts.enumerated() {
            var stations: [Int] = []
            if followsStations(p) {
                for j in stride(from: i - 1, through: 0, by: -1) {
                    guard !isEasy(parts[j].label), !isRun(parts[j]), (parts[j].sets ?? 1) == 1,
                          units.last?.main == j, units.last?.stations.isEmpty == true else { break }
                    stations.insert(j, at: 0)
                    units.removeLast()
                }
                if stations.count > (p.sets ?? 1) {
                    units += stations.map { Unit(main: $0) }
                    stations = []
                }
            }
            units.append(Unit(stations: stations, main: i))
        }
        return units
    }

    static func followsStations(_ p: Part) -> Bool {
        let text = "\(p.label) \(p.notes ?? "")".lowercased()
        return isRun(p) && (p.sets ?? 1) > 1
            && (text.contains("after each station") || text.contains("alternating the stations above"))
    }

    static func isRun(_ p: Part) -> Bool {
        if let id = p.exerciseId?.lowercased() { return id == "run" || id.hasPrefix("run_") }
        let words = p.label.lowercased().split { !$0.isLetter }
        return isCardio(p) && words.contains { ["run", "runs", "running", "jog", "jogging", "km"].contains($0) }
    }

    /// One rep's dose, without the clock or count (those sit in the ring):
    /// "at 5:30 per km", "16 kg · effort 7 of 10", "1 km · effort 4 of 10".
    static func repDetail(_ p: Part) -> String {
        var parts: [String] = []
        if p.durationS != nil, let m = p.distanceM { parts.append(distance(m)) }
        if p.durationS != nil, let r = p.reps { parts.append("\(r) reps") }
        if let pace = p.targetPaceSKm { parts.append("at \(Pace.format(pace)) per km") }
        if let kg = p.loadKg, kg > 0 {
            parts.append(String(format: "%g kg", kg) + (MoveLibrary.entry(p.exerciseId)?.weightEachHand == true ? " each hand" : ""))
        }
        if let rpe = p.targetRpe, p.targetPaceSKm == nil { parts.append(Effort.label(rpe)) }
        return parts.joined(separator: " · ")
    }

    /// The ring's text for a step without a clock.
    static func amount(_ p: Part) -> (String?, String?) {
        let side = isEachSide(p) ? "each side" : nil
        if let reps = p.reps { return ("\(reps)", [reps == 1 ? "rep" : "reps", side].compactMap { $0 }.joined(separator: " ")) }
        if let m = p.distanceM { return (distance(m), side) }
        return (nil, nil)
    }

    /// The plan's reps, metres or seconds are for each side.
    static func isEachSide(_ p: Part) -> Bool { MoveLibrary.entry(p.exerciseId)?.eachSide == true }

    public static func distance(_ m: Int) -> String {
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

    /// The rest between sets for the amounts line: what the plan wrote, or
    /// the timer's own rest between strength sets. Nil when there is none.
    public static func rest(for block: PlanBlock) -> Recovery? {
        guard (block.sets ?? 1) > 1 else { return nil }
        return splitRecovery(block.notes).0
            ?? (isCardio(Part(block)) ? nil : Recovery(title: "Rest", seconds: setRestSeconds))
    }

    /// The block's note without the rest sentence, in plain words. Nil when
    /// nothing else is written.
    public static func note(for block: PlanBlock) -> String? {
        let note = (block.sets ?? 1) > 1 ? splitRecovery(block.notes).1 : block.notes ?? ""
        return note.isEmpty ? nil : PlainWords.clean(note)
    }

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

private extension String {
    /// "Sled push" as "sled push", but "SkiErg" stays as it is.
    var lowercasedFirst: String {
        let word = prefix { $0 != " " }
        return word.dropFirst().contains(where: \.isUppercase) ? self : prefix(1).lowercased() + dropFirst()
    }
}
