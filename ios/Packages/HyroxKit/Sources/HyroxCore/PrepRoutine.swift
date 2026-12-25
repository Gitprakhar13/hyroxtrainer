import Foundation

/// One move of a warm-up or cool-down with its amount for the day.
public struct PrepStep: Identifiable, Equatable, Sendable {
    public var move: PrepMove
    public var reps: Int?
    public var seconds: Int?
    public var sets: Int = 1

    public var id: String { move.id }
    public var eachSide: Bool { move.eachSide }
    public var eachWay: Bool { move.eachWay }

    init(_ move: PrepMove) {
        self.move = move
        reps = move.reps
        seconds = move.seconds
    }

    /// "2 × 10 each side", "30 seconds each side, twice", "1 minute".
    public var amount: String {
        var text = reps.map { "\($0)" } ?? Self.duration(seconds ?? 0)
        if eachSide { text += " each side" }
        if eachWay { text += " each way" }
        // Counted moves read like the main work: "3 × 10".
        if reps != nil { return sets > 1 ? "\(sets) × \(text)" : text }
        switch sets {
        case ...1: return text
        case 2: return text + ", twice"
        default: return text + ", \(sets) times"
        }
    }

    /// How many times the move is done: two sides, or two directions, per set.
    public var rounds: Int { sets * (eachSide || eachWay ? 2 : 1) }

    /// Seconds the move takes, with the time to swap sides.
    var length: Int {
        let once = seconds ?? (reps ?? 0) * move.secondsPerRep
        let swaps = seconds == nil ? 0 : (rounds - 1) * PrepRoutine.swapSeconds
        return once * rounds + swaps
    }

    private static func duration(_ s: Int) -> String {
        if s == 60 { return "1 minute" }
        if s > 60, s % 60 == 0 { return "\(s / 60) minutes" }
        return "\(s) seconds"
    }
}

/// Turns "Dynamic warm-up, 5 minutes, focus on hips" into real moves: the
/// ones the coach's note names first, then moves for the body areas in the
/// note, then for the day's exercises, with amounts that fill the time.
/// The same block always gives the same moves.
public enum PrepRoutine {
    /// Time to get into the next move, and to swap sides in a hold.
    public static let changeSeconds = 10
    public static let swapSeconds = 5

    /// The moves in a warm-up, cool-down or stretching block. Empty for
    /// anything that already says what to do (a walk, a jog, an exercise).
    public static func steps(for block: PlanBlock, in session: PlannedSession) -> [PrepStep] {
        let blocks = session.blocks.sorted { $0.position < $1.position }
        guard let index = blocks.firstIndex(where: { $0.id == block.id }) else { return [] }
        return steps(for: index, of: blocks)
    }

    /// The same, for the block at `index` of a session's blocks in plan order.
    public static func steps(for index: Int, of blocks: [PlanBlock]) -> [PrepStep] {
        let block = blocks[index]
        guard isPrep(block) else { return [] }
        let text = Self.text(block)
        let named = self.named(in: text)

        // "Glute bridge, 2 sets of 12": the plan gave the amounts itself.
        if !named.isEmpty, block.sets ?? 1 > 1 || block.reps != nil, block.durationS ?? 0 <= 90 {
            return named.map { move in
                var step = PrepStep(move)
                step.sets = block.sets ?? 1
                if step.reps != nil, let reps = block.reps { step.reps = reps }
                if step.seconds != nil, let seconds = block.durationS { step.seconds = seconds }
                return step
            }
        }

        let budget = block.durationS.map { $0 * (block.sets ?? 1) } ?? 300
        let part = self.part(of: index, in: blocks, text: text)
        let pool = PrepMove.all.filter { part == nil || $0.part == part }
        var picked = pick(count: count(for: budget), from: pool, named: named, text: text, blocks: blocks, part: part,
                          moving: movingStart(index, blocks, part: part, text: text))
        // Never longer than planned, but always at least two moves.
        while picked.count > 2, length(picked) > limit(budget) { picked.removeLast() }
        // Walking or marching first, then in the library's order: standing, then on the floor.
        let first = picked.first
        picked.sort { a, b in
            if let first, isMoving(first), a.id == first.id || b.id == first.id { return a.id == first.id && b.id != first.id }
            return order(a.move) < order(b.move)
        }
        return fill(picked, to: budget)
    }

    // MARK: Reading the block

    private static let prepWords = ["stretch", "mobil", "dynamic", "activat", "opener", "leg swing", "arm circle", "hip circle",
                                    "ankle circle", "cat-cow", "glute bridge", "ankle rock"]
    private static let otherWork = ["walk", "jog", "run", "row", "bike", "ski", "cycl", "swim"]

    static func isPrep(_ b: PlanBlock) -> Bool {
        guard b.exerciseId == nil || b.exerciseId == "mobility", b.distanceM == nil else { return false }
        let label = b.label.lowercased(), all = text(b)
        // "Easy bike, row or mobility" and "Mobility (instead of run)" are the person's own choice of work.
        if label.contains("bike") || label.contains("instead of") { return false }
        // Lying down and breathing already says what to do.
        if label.contains("breath") || label.contains("relax"), !label.contains("stretch") { return false }
        if prepWords.contains(where: all.contains) { return true }
        if b.exerciseId == "mobility" { return true }
        return (label.contains("warm") || label.contains("cool")) && !otherWork.contains(where: { words(all).contains(prefix: $0) })
    }

    private static func text(_ b: PlanBlock) -> String { "\(b.label) \(b.notes ?? "")".lowercased() }

    private static func words(_ text: String) -> [String] { text.split { !$0.isLetter }.map(String.init) }

    /// Warm-up or cool-down moves; nil when a block mixes both, such as a
    /// recovery day's mobility.
    private static func part(of index: Int, in blocks: [PlanBlock], text: String) -> PrepMove.Part? {
        let label = blocks[index].label.lowercased()
        if ["cool", "post", "static"].contains(where: label.contains) { return .coolDown }
        if ["warm", "dynamic", "activat", "pre-run"].contains(where: label.contains) { return .warmUp }
        if label.contains("stretch") { return .coolDown }
        if text.contains("dynamic") { return .warmUp }
        let work = blocks.indices.filter { !isPrep(blocks[$0]) }
        guard let first = work.first, let last = work.last else { return nil }
        return index < first ? .warmUp : index > last ? .coolDown : nil
    }

    /// Phrases a note uses for a move, longest first where one holds another.
    private static let phrases: [(String, String)] = [
        ("leg swing", "leg_swing"), ("hip circle", "hip_circle"), ("hip opener", "hip_circle"), ("ankle", "ankle_rock"),
        ("squat", "slow_squat"), ("knee bend", "slow_squat"), ("lunge", "lunge_reach"), ("greatest stretch", "lunge_reach"),
        ("hip hinge", "hip_hinge"), ("glute bridge", "glute_bridge"), ("arm circle", "arm_circle"), ("arm swing", "arm_circle"),
        ("shoulder circle", "arm_circle"), ("shoulder roll", "arm_circle"), ("shoulder rotation", "arm_circle"),
        ("cat-cow", "cat_cow"), ("thoracic rotation", "upper_back_turn"), ("spine twist", "upper_back_turn"),
        ("wrist", "wrist_circle"), ("hip flexor", "hip_flexor_stretch"), ("chest opener", "chest_stretch"),
        ("child's pose", "childs_pose"), ("hamstring and calf stretch", "calf_stretch"), ("hamstring stretch", "hamstring_stretch"),
        ("hamstring and calf stretch", "hamstring_stretch"), ("calf stretch", "calf_stretch"),
    ]

    static func named(in text: String) -> [PrepMove] {
        let ids = Set(phrases.filter { text.contains($0.0) }.map(\.1))
        return PrepMove.all.filter { ids.contains($0.id) }
    }

    private static let areaWords: [(String, PrepMove.Area)] = [
        ("hip", .hips), ("groin", .groin), ("inner thigh", .groin), ("hamstring", .hamstrings), ("calf", .calves),
        ("calves", .calves), ("ankle", .ankles), ("quad", .quads), ("thigh", .quads), ("glute", .glutes), ("knee", .knees),
        ("lower back", .lowerBack), ("upper back", .upperBack), ("thoracic", .upperBack), ("spine", .upperBack),
        ("shoulder", .shoulders), ("chest", .chest), ("lats", .lats), ("tricep", .triceps), ("forearm", .forearms),
        ("wrist", .wrists), ("core", .core), ("lower body", .legs), ("leg", .legs),
    ]

    private static func areas(in text: String) -> Set<PrepMove.Area> {
        var out = Set(areaWords.filter { text.contains($0.0) }.map(\.1))
        // "Lower body: calves and hamstrings" means calves and hamstrings.
        guard out.subtracting([.legs]).isEmpty else { return out }
        if text.contains("upper body") { out.formUnion([.shoulders, .upperBack, .chest]) }
        if text.contains("lower body") { out.formUnion([.hips, .hamstrings, .calves, .quads]) }
        if text.contains("full body") || text.contains("total body") { out.formUnion([.hips, .hamstrings, .upperBack, .shoulders]) }
        return out
    }

    /// What the day's exercises ask of the body.
    private static func areas(of exerciseID: String?) -> Set<PrepMove.Area> {
        switch exerciseID {
        case "run", "bike": [.legs, .hips, .calves, .hamstrings]
        case "wall_balls", "goblet_squat", "back_squat", "db_thruster", "wall_sit", "leg_press":
            [.legs, .hips, .knees, .quads, .ankles]
        case "sandbag_lunges", "walking_lunge", "split_squat", "bulgarian_split_squat", "step_up":
            [.legs, .hips, .quads, .glutes]
        case "sled_push": [.legs, .calves, .ankles, .quads]
        case "sled_pull", "deadlift", "romanian_deadlift", "kb_swing", "hip_thrust": [.hamstrings, .glutes, .lowerBack, .hips]
        case "row", "bent_over_row", "cable_row": [.upperBack, .hamstrings, .lats]
        case "skierg", "pull_up", "lat_pulldown": [.lats, .shoulders, .upperBack]
        case "push_press", "db_press": [.shoulders, .chest, .triceps]
        case "burpee", "burpee_broad_jump", "box_jump": [.legs, .hips, .chest, .calves]
        case "farmers_carry", "farmer_hold", "suitcase_hold", "plate_pinch": [.forearms, .shoulders, .wrists]
        case "plank", "dead_bug", "pallof_press", "hanging_knee_raise", "copenhagen_plank": [.core, .hips]
        default: []
        }
    }

    /// The unweighted version of a day's exercise, to practise it first.
    private static func rehearsal(of exerciseID: String?) -> String? {
        switch exerciseID {
        case "wall_balls", "goblet_squat", "back_squat", "db_thruster", "leg_press": "slow_squat"
        case "sandbag_lunges", "walking_lunge", "split_squat", "bulgarian_split_squat", "step_up": "lunge_reach"
        case "deadlift", "romanian_deadlift", "kb_swing", "bent_over_row": "hip_hinge"
        case "hip_thrust": "glute_bridge"
        default: nil
        }
    }

    // MARK: Picking

    private static func count(for budget: Int) -> Int {
        switch budget {
        case ..<200: 3
        case ...240: 4
        case ...600: 5
        case ...900: 7
        default: min(PrepMove.all.count, 7 + (budget - 900) / 150)
        }
    }

    /// Marching or walking first, unless the block follows a walk or run,
    /// or the note asks for a walk.
    private static func movingStart(_ index: Int, _ blocks: [PlanBlock], part: PrepMove.Part?, text: String) -> String? {
        if words(text).contains(prefix: "walk") { return "slow_walk" }
        let before = index > 0 ? blocks[index - 1] : nil
        let wasMoving = before.map { b in
            ["run", "row", "bike", "skierg"].contains(b.exerciseId)
                || (b.exerciseId == nil && otherWork.contains { words(b.label.lowercased()).contains(prefix: $0) })
        } ?? false
        switch part {
        case .warmUp: return wasMoving ? nil : "march"
        case .coolDown:
            // A walk settles your breathing after a run too, but not after a walk.
            let walked = before.map { words($0.label.lowercased()).contains(prefix: "walk") || $0.label.lowercased().contains("cool") } ?? false
            return walked ? nil : "slow_walk"
        case nil: return nil
        }
    }

    private static func pick(count: Int, from pool: [PrepMove], named: [PrepMove], text: String, blocks: [PlanBlock],
                             part: PrepMove.Part?, moving: String?) -> [PrepStep] {
        let asked = areas(in: text)
        var day: [PrepMove.Area: Int] = [:]
        for b in blocks { for a in areas(of: b.exerciseId) { day[a, default: 0] += 1 } }
        let rehearsals = Set(blocks.compactMap { rehearsal(of: $0.exerciseId) })
        var covered: [PrepMove.Area: Int] = [:]
        var out: [PrepMove] = []
        if let moving, let move = PrepMove.move(moving) { out.append(move) }

        func score(_ m: PrepMove) -> Int {
            var s = (named.contains(m) ? 100 : 0) + (rehearsals.contains(m.id) ? 10 : 0)
            for a in m.areas {
                // Each area counts for less once a move has covered it.
                let share = 1 + (covered[a] ?? 0) * 4
                if asked.contains(a) { s += (a == m.areas.first ? 36 : 24) / share }
                s += min(day[a] ?? 0, 3) * 3 / share
            }
            return s
        }
        while out.count < count {
            // A short cool-down gives the areas asked for longer holds, not more stretches.
            if part == .coolDown, count <= 5, out.count >= 4, !asked.isEmpty, asked.isSubset(of: covered.keys) { break }
            let left = pool.filter { !out.contains($0) && !["march", "slow_walk"].contains($0.id) }
            guard let best = left.max(by: { (score($0), -order($0)) < (score($1), -order($1)) }) else { break }
            out.append(best)
            if let main = best.areas.first { covered[main, default: 0] += 1 }
        }
        return out.map(PrepStep.init)
    }

    private static func isMoving(_ s: PrepStep) -> Bool { ["march", "slow_walk"].contains(s.id) }

    private static func order(_ m: PrepMove) -> Int { PrepMove.all.firstIndex(of: m) ?? 0 }

    // MARK: Fitting the time

    static func length(_ steps: [PrepStep]) -> Int {
        steps.map(\.length).reduce(0, +) + max(0, steps.count - 1) * changeSeconds
    }

    private static func limit(_ budget: Int) -> Int { budget + budget / 10 }

    /// Second and third rounds while they fit, then a longer walk or march.
    private static func fill(_ steps: [PrepStep], to budget: Int) -> [PrepStep] {
        var steps = steps
        for sets in 2...3 {
            for i in steps.indices where !isMoving(steps[i]) {
                var longer = steps
                longer[i].sets = sets
                if length(longer) <= limit(budget) { steps = longer }
            }
        }
        if let i = steps.firstIndex(where: isMoving) {
            while let s = steps[i].seconds, s < 180, length(steps) + 30 <= budget { steps[i].seconds = s + 30 }
        }
        return steps
    }
}

private extension Array where Element == String {
    /// Whether any word starts like this ("walk" for "walking").
    func contains(prefix: String) -> Bool { contains { $0.hasPrefix(prefix) } }
}
