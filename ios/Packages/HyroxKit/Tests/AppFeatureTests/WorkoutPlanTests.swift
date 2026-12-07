import XCTest
@testable import AppFeature
@testable import HyroxCore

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
        XCTAssertEqual(squatRests.map(\.seconds), [60, 60])
        let rdlRests = steps.filter { $0.part == 1 && $0.kind == .rest }
        // The change-over rest, then the plan's own 90 s between sets.
        XCTAssertEqual(rdlRests.map(\.seconds), [30, 90, 90])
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
}
