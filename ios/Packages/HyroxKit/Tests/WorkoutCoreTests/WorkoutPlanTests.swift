import XCTest
@testable import HyroxCore
@testable import WorkoutCore

final class WorkoutPlanTests: XCTestCase {
    typealias Part = WorkoutPlan.Part

    /// The beginner jog/walk session from the screenshot.
    private let jogWalk = [
        Part(label: "Brisk walk to warm up", durationS: 300, targetRpe: 2),
        Part(label: "Jog", exerciseId: "run", sets: 8, durationS: 60, targetRpe: 4,
             notes: "Walk 90 s after each jog. Talk-test pace: you can speak in full sentences."),
        Part(label: "Walk to cool down", durationS: 300, targetRpe: 1),
    ]

    func testJogWalkStepsThroughEveryRepWithTheWrittenWalk() {
        let steps = WorkoutPlan.steps(for: jogWalk)
        let jogs = steps.filter { $0.title == "Jog" }
        let walks = steps.filter { $0.kind == .recovery }
        XCTAssertEqual(jogs.count, 8)
        XCTAssertTrue(jogs.allSatisfy { $0.seconds == 60 })
        XCTAssertEqual(jogs.map(\.tag).first, "Round 1 of 8")
        XCTAssertEqual(jogs.map(\.tag).last, "Round 8 of 8")
        // A walk between jogs, none after the last one.
        XCTAssertEqual(walks.count, 7)
        XCTAssertTrue(walks.allSatisfy { $0.title == "Walk" && $0.seconds == 90 })
        // The walk sentence became its own step; the rest of the note stays.
        XCTAssertEqual(jogs[0].detail, "Easy effort (4 of 10). Talk-test pace: you can speak in full sentences")
    }

    func testThirtySecondRestOnlyWhenTheExerciseChanges() {
        let steps = WorkoutPlan.steps(for: jogWalk)
        let rests = steps.filter { $0.kind == .rest }
        XCTAssertEqual(rests.count, 2)
        XCTAssertTrue(rests.allSatisfy { $0.seconds == WorkoutPlan.changeRestSeconds })
        // Warm-up, rest, jog 1 ... ; ... jog 8, rest, cool-down.
        XCTAssertEqual(steps[1].kind, .rest)
        XCTAssertEqual(steps[2].title, "Jog")
        XCTAssertEqual(steps[steps.count - 2].kind, .rest)
        XCTAssertEqual(steps[steps.count - 3].tag, "Round 8 of 8")
        // Nothing but the written walk between two jogs.
        for (a, b) in zip(steps, steps.dropFirst()) where a.title == "Jog" && b.part == a.part {
            XCTAssertEqual(b.kind, .recovery)
        }
        XCTAssertEqual(steps.count, 1 + 1 + 15 + 1 + 1)
        XCTAssertEqual(steps.map(\.id), Array(steps.indices))
    }

    func testStrengthSetsShowRepsAndRestBetweenSets() {
        let steps = WorkoutPlan.steps(for: [
            Part(label: "Goblet squat", exerciseId: "goblet_squat", sets: 3, reps: 10, loadKg: 16,
                 notes: "Learn the pattern: slow down, drive up"),
            Part(label: "Romanian deadlift", exerciseId: "romanian_deadlift", sets: 3, reps: 10,
                 notes: "Rest 90 s between sets. Flat back"),
        ])
        let squats = steps.filter { $0.title == "Goblet squat" }
        XCTAssertEqual(squats.map(\.tag), ["Set 1 of 3", "Set 2 of 3", "Set 3 of 3"])
        XCTAssertTrue(squats.allSatisfy { $0.seconds == nil && $0.amount == "10" && $0.amountCaption == "reps" })
        XCTAssertEqual(squats[0].detail, "16 kg. Learn the pattern: slow down, drive up")
        let squatRests = steps.filter { $0.part == 0 && $0.kind == .rest }
        XCTAssertEqual(squatRests.map(\.seconds), [75, 75])
        let rdlRests = steps.filter { $0.part == 1 && $0.kind == .rest }
        // The change-over rest, then the plan's own 90 s between sets.
        XCTAssertEqual(rdlRests.map(\.seconds), [30, 90, 90])
    }

    func testOneSidedExercisesSayEachSide() {
        let steps = WorkoutPlan.steps(for: [
            Part(label: "Split squat", exerciseId: "split_squat", sets: 2, reps: 10, loadKg: 12),
            Part(label: "Suitcase hold", exerciseId: "suitcase_hold", durationS: 30)])
        XCTAssertEqual(steps[0].amount, "10")
        XCTAssertEqual(steps[0].amountCaption, "reps each side")
        // A hold runs its clock once for each side.
        let hold = steps.filter { $0.part == 1 }
        XCTAssertEqual(hold.map(\.title), ["Rest", "Suitcase hold", "Swap sides", "Suitcase hold"])
        XCTAssertEqual(hold.map(\.seconds), [30, 30, PrepRoutine.swapSeconds, 30])
        XCTAssertEqual(hold.last?.tag, "Part 2 of 2 · Side 2 of 2")
        XCTAssertEqual(steps.map(\.id), Array(steps.indices))
    }

    func testWeightForEachHandSaysSo() {
        let carry = WorkoutPlan.steps(for: [Part(label: "Farmers carry", exerciseId: "farmers_carry", distanceM: 200, loadKg: 24)])
        XCTAssertEqual(carry[0].detail, "24 kg each hand")
    }

    func testRunningRepsGetNoRestThePlanDidNotWrite() {
        let steps = WorkoutPlan.steps(for: [
            Part(label: "1 km at race pace after each station", exerciseId: "run", sets: 4, distanceM: 1000,
                 targetPaceSKm: 300, notes: "4 rounds, alternating the stations above"),
        ])
        XCTAssertEqual(steps.count, 4)
        XCTAssertTrue(steps.allSatisfy { $0.kind == .work && $0.amount == "1 km" })
    }

    func testRecoveryReading() {
        XCTAssertEqual(WorkoutPlan.recovery(in: "Walk 90 s after each jog"), .init(title: "Walk", seconds: 90))
        XCTAssertEqual(WorkoutPlan.recovery(in: "2 min easy jog between"), .init(title: "Easy jog", seconds: 120))
        XCTAssertEqual(WorkoutPlan.recovery(in: "Rest 60-90 seconds between sets"), .init(title: "Rest", seconds: 60))
        XCTAssertEqual(WorkoutPlan.recovery(in: "Walk 1.5 min after each run"), .init(title: "Walk", seconds: 90))
        XCTAssertNil(WorkoutPlan.recovery(in: "Walk for a minute if you need to"))
        XCTAssertNil(WorkoutPlan.recovery(in: "Pause for a second at the top"))
        XCTAssertNil(WorkoutPlan.recovery(in: "3 sets, alternating"))
    }

    func testCrunchesAreNotARun() {
        XCTAssertFalse(WorkoutPlan.isCardio(Part(label: "Crunches", sets: 3, reps: 15)))
        XCTAssertTrue(WorkoutPlan.isCardio(Part(label: "Easy jog", sets: 4, durationS: 120)))
    }

    // MARK: Race-like sessions

    private let sim = [
        Part(label: "Easy warm-up jog", exerciseId: "run", durationS: 600),
        Part(label: "Run 1", exerciseId: "run", distanceM: 1000),
        Part(label: "SkiErg", exerciseId: "skierg", distanceM: 1000),
        Part(label: "Run 2", exerciseId: "run", distanceM: 1000),
        Part(label: "Sled push", exerciseId: "sled_push", distanceM: 50, loadKg: 152),
        Part(label: "Easy cool-down jog", exerciseId: "run", durationS: 300),
    ]

    func testSimulationHasOpenChangeoversInsteadOfRests() {
        let steps = WorkoutPlan.steps(for: sim, raceLike: true)
        XCTAssertEqual(steps.map(\.title), ["Easy warm-up jog", "Rest", "Run 1", "Changeover", "SkiErg", "Changeover",
                                            "Run 2", "Changeover", "Sled push", "Rest", "Easy cool-down jog"])
        let changeovers = steps.filter { $0.kind == .changeover }
        XCTAssertTrue(changeovers.allSatisfy { $0.seconds == nil && $0.isBreak && !$0.isPartOfExercise })
        XCTAssertEqual(changeovers.map(\.detail), ["Go straight to SkiErg.", "Go straight to run 2.", "Go straight to sled push."])
        // The same blocks in an ordinary session keep their rests.
        XCTAssertFalse(WorkoutPlan.steps(for: sim).contains { $0.kind == .changeover })
    }

    private func afterEachStation(rounds: Int, stationSets: Int? = nil) -> [Part] {
        [Part(label: "Warm-up", exerciseId: "run", distanceM: 1500),
         Part(label: "Sled push", exerciseId: "sled_push", sets: stationSets, distanceM: 25),
         Part(label: "Rowing", exerciseId: "row", distanceM: 500),
         Part(label: "1 km at race pace after each station", exerciseId: "run", sets: rounds, distanceM: 1000,
              notes: "\(rounds) rounds, alternating the stations above")]
    }

    func testRunsAfterEachStationAlternateWithTheStations() {
        let steps = WorkoutPlan.steps(for: afterEachStation(rounds: 3), raceLike: true)
        let work = steps.filter { $0.kind == .work }
        let run = "1 km at race pace after each station"
        XCTAssertEqual(work.map(\.title), ["Warm-up", "Sled push", run, "Rowing", run, "Sled push", run])
        XCTAssertEqual(work.map(\.round), [nil, 1, 1, 2, 2, 3, 3])
        XCTAssertEqual(work.dropFirst().map(\.tag).last, "Round 3 of 3")
        XCTAssertEqual(steps.filter { $0.kind == .changeover }.count, 5)
        XCTAssertEqual(steps[1].kind, .rest, "a breather after the warm-up")
        XCTAssertEqual(steps.map(\.id), Array(steps.indices))
    }

    func testBlocksThatDoNotPairUpStayInTheOrderWritten() {
        let few = WorkoutPlan.steps(for: Array(afterEachStation(rounds: 2)[0...1]) + [
            Part(label: "SkiErg", exerciseId: "skierg", distanceM: 500)] + Array(afterEachStation(rounds: 2)[2...3]))
        XCTAssertEqual(few.filter { $0.kind == .work }.map(\.part), [0, 1, 2, 3, 4, 4])
        // Stations with their own sets aren't split up; only plain ones pair.
        let sets = WorkoutPlan.steps(for: afterEachStation(rounds: 2, stationSets: 3))
        XCTAssertEqual(sets.filter { $0.kind == .work }.map(\.part), [0, 1, 1, 1, 2, 3, 2, 3])
    }

    // MARK: Warm-up and cool-down moves

    func testAWarmUpRunsMoveByMove() throws {
        let moves = [PrepStep(try XCTUnwrap(PrepMove.move("march"))), PrepStep(try XCTUnwrap(PrepMove.move("leg_swing"))),
                     PrepStep(try XCTUnwrap(PrepMove.move("calf_stretch")))]
        var warmUp = Part(label: "Dynamic warm-up", durationS: 300)
        warmUp.moves = moves
        let steps = WorkoutPlan.steps(for: [warmUp, Part(label: "Goblet squat", exerciseId: "goblet_squat", reps: 10)])
        XCTAssertEqual(steps.map(\.title), ["March on the spot", "Leg swings", "Next: Calf stretch", "Calf stretch",
                                            "Swap sides", "Calf stretch", "Rest", "Goblet squat"])
        XCTAssertEqual(steps.map(\.id), Array(steps.indices))
        XCTAssertEqual(steps[0].seconds, 60)
        XCTAssertNil(steps[1].seconds)
        XCTAssertEqual(steps[1].amount, "10")
        XCTAssertEqual(steps[1].amountCaption, "reps each side")
        XCTAssertEqual(steps[1].tag, "Move 2 of 3")
        XCTAssertEqual(steps[3].moveID, "calf_stretch")
        XCTAssertTrue(steps.dropLast(2).allSatisfy { $0.part == 0 })
    }

    func testARepeatedMoveSaysWhichRoundItIs() throws {
        var warmUp = Part(label: "Dynamic warm-up", durationS: 300)
        warmUp.moves = [PrepStep(try XCTUnwrap(PrepMove.move("leg_swing"))), PrepStep(try XCTUnwrap(PrepMove.move("calf_stretch")))]
        warmUp.moves[0].sets = 3
        warmUp.moves[1].sets = 2
        let work = WorkoutPlan.steps(for: [warmUp]).filter { $0.kind == .work }
        XCTAssertEqual(work.map(\.tag), (1...3).map { "Move 1 of 2 · Round \($0) of 3" }
                       + [(1, 1), (1, 2), (2, 1), (2, 2)].map { "Move 2 of 2 · Round \($0.0) of 2 · Side \($0.1) of 2" })
        XCTAssertTrue(work[0].detail.contains("then swap legs"))
        XCTAssertFalse(work[3].detail.contains("swap"), "the app swaps sides itself")
    }

    func testRestAndNoteForTheAmountsLine() {
        var b = PlanBlock(id: UUID(), position: 1, exerciseId: "dead_bug", label: "Dead bug")
        b.sets = 3
        b.reps = 10
        b.notes = "Rest 45 seconds. Press your lower back flat."
        XCTAssertEqual(WorkoutPlan.rest(for: b), .init(title: "Rest", seconds: 45))
        XCTAssertEqual(WorkoutPlan.note(for: b), "Press your lower back flat")
        b.notes = nil
        XCTAssertEqual(WorkoutPlan.rest(for: b)?.seconds, WorkoutPlan.setRestSeconds)
        XCTAssertNil(WorkoutPlan.note(for: b))
        b.sets = 1
        XCTAssertNil(WorkoutPlan.rest(for: b))
    }
}
