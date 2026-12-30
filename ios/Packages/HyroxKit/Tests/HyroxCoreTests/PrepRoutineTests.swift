import XCTest
@testable import HyroxCore

final class PrepRoutineTests: XCTestCase {
    private func block(_ label: String, _ exercise: String? = nil, seconds: Int? = nil, sets: Int? = nil, reps: Int? = nil,
                       notes: String? = nil) -> PlanBlock {
        var b = PlanBlock(id: UUID(), position: 1, exerciseId: exercise, label: label)
        b.durationS = seconds; b.sets = sets; b.reps = reps; b.notes = notes
        return b
    }

    private func moves(_ index: Int, _ blocks: [PlanBlock]) -> [PrepStep] { PrepRoutine.steps(for: index, of: blocks) }

    /// Prakhar's Thursday, the session that started this.
    private var thursday: [PlanBlock] {
        [block("Dynamic warm-up", "mobility", seconds: 300, notes: "Focus on opening up your hips and shoulders."),
         block("Light goblet squats", "goblet_squat", sets: 3, reps: 10),
         block("Dead bug", "dead_bug", sets: 3, reps: 10),
         block("Light farmers carry", "farmers_carry", sets: 3),
         block("Cool-down stretching", seconds: 300, notes: "Stretch your hamstrings and upper back.")]
    }

    func testAWarmUpNamesRealMovesForWhatTheCoachAsked() {
        XCTAssertEqual(moves(0, thursday).map { "\($0.id) \($0.amount)" },
                       ["march 1 minute", "leg_swing 10 reps each side, 2 rounds", "slow_squat 10 reps", "lunge_reach 5 reps each side", "arm_circle 10 reps each way"])
    }

    func testACoolDownStretchesWhatTheCoachAsked() {
        XCTAssertEqual(moves(4, thursday).map { "\($0.id) \($0.amount)" },
                       ["slow_walk 1 minute", "hamstring_stretch 30 seconds each side, 2 rounds", "childs_pose 1 minute", "self_hug 30 seconds"])
    }

    func testMovesFitTheTimeAndAreAlwaysTheSame() {
        for seconds in [180, 240, 300, 480, 600, 1200, 2100] {
            var day = thursday
            day[0].durationS = seconds
            day[4].durationS = seconds
            for i in [0, 4] {
                let steps = moves(i, day)
                XCTAssertGreaterThanOrEqual(steps.count, 2)
                XCTAssertLessThanOrEqual(PrepRoutine.length(steps), seconds * 11 / 10, "\(seconds)")
                XCTAssertEqual(steps, moves(i, day))
                XCTAssertEqual(Set(steps.map(\.id)).count, steps.count)
            }
        }
    }

    func testMovesTheCoachNamesComeFirst() {
        let day = [block("Dynamic warm-up", seconds: 300, notes: "Perform leg swings, lunges, and arm circles."),
                   block("Run", "run", seconds: 1200)]
        XCTAssertEqual(Set(moves(0, day).map(\.id)).intersection(["leg_swing", "lunge_reach", "arm_circle"]).count, 3)
    }

    func testAmountsThePlanWroteAreKept() {
        let day = [block("Glute bridge", "mobility", sets: 2, reps: 12),
                   block("Hip flexor stretch", "mobility", seconds: 45, sets: 2)]
        XCTAssertEqual(moves(0, day).map(\.amount), ["12 reps, 2 rounds"])
        XCTAssertEqual(moves(1, day).map(\.amount), ["45 seconds each side, 2 rounds"])
    }

    func testAWalkInTheNoteComesFirst() {
        let day = [block("Warm-up walk and dynamic prep", seconds: 300, notes: "Walk and perform gentle leg swings."),
                   block("Run", "run", seconds: 1200)]
        XCTAssertEqual(moves(0, day).first?.id, "slow_walk")
        XCTAssertTrue(moves(0, day).contains { $0.id == "leg_swing" })
    }

    func testBlocksThatAlreadySayWhatToDoStayAsTheyAre() {
        let blocks = [block("Brisk walk to warm up", seconds: 300), block("Warm-up jog", "run", seconds: 600),
                      block("Easy walking warm-up", seconds: 300, notes: "Walk at an easy pace."),
                      block("Easy bike, row or mobility", seconds: 1200),
                      block("Deep breathing and relaxation", seconds: 300), block("Dead bug", "dead_bug", sets: 3, reps: 10)]
        for i in blocks.indices { XCTAssertEqual(moves(i, blocks), [], blocks[i].label) }
    }
}
