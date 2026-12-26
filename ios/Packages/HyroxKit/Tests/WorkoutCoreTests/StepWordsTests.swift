import XCTest
@testable import HyroxCore
@testable import WorkoutCore

final class StepWordsTests: XCTestCase {
    private func words(_ parts: [WorkoutPlan.Part], raceLike: Bool = false) -> [StepWords] {
        var plan = WorkoutPlan(sample: SamplePlan.racer().today)
        plan.steps = WorkoutPlan.steps(for: parts, raceLike: raceLike)
        return plan.steps.indices.map(plan.words)
    }

    func testCountedAndTimedStepsAndTheirRests() {
        let w = words([.init(label: "Goblet squat", exerciseId: "goblet_squat", sets: 2, reps: 30, loadKg: 16, notes: "Push the floor away"),
                       .init(label: "Plank", exerciseId: "plank", durationS: 45)])
        XCTAssertEqual(w[0], StepWords(title: "Goblet squat", dose: "Set 1 of 2 · 16 kg", cue: "Push the floor away",
                                       caption: "reps", action: "Done", figure: "goblet_squat"))
        XCTAssertEqual(w[1], StepWords(title: "Next: set 2 of 2", dose: "Goblet squat · 30 reps · 16 kg", cue: "",
                                       caption: "of rest left", action: "I’m Ready", figure: "goblet_squat"))
        XCTAssertEqual(w[3], StepWords(title: "Next: Plank", dose: "0:45", cue: "", caption: "of rest left",
                                       action: "I’m Ready", figure: "plank"))
        XCTAssertEqual(w[4].caption, "left")
        XCTAssertEqual(w[4].action, "Finish")
        XCTAssertFalse(w[4].cue.isEmpty, "how to do it, when the coach wrote nothing")
    }

    func testAWalkBetweenJogsIsNotARest() {
        let w = words([.init(label: "Jog", exerciseId: "run", sets: 2, durationS: 60, notes: "Walk 90 s after each jog")])
        XCTAssertEqual(w[0].action, "Skip")
        XCTAssertEqual(w[1], StepWords(title: "Walk", dose: "Then round 2 of 2.", cue: "", caption: "left", action: "Skip", figure: "slow_walk"))
    }

    func testAChangeoverPointsToTheNextStation() {
        let w = words([.init(label: "Run 1", exerciseId: "run", distanceM: 1000),
                       .init(label: "Sled push", exerciseId: "sled_push", distanceM: 50, loadKg: 152)], raceLike: true)
        XCTAssertEqual(w[1], StepWords(title: "Next: Sled push", dose: "50 m · 152 kg", cue: "", caption: "so far", action: "Go", figure: "sled_push"))
    }

    // MARK: Effort on steady runs

    private func guide(_ level: Int, seconds: Int = 1800) -> EffortGuide? {
        EffortGuide(WorkoutPlan.steps(for: [.init(label: "Easy run", exerciseId: "run", durationS: seconds, targetRpe: level)])[0])
    }

    func testOnlyLongRunsAreGuidedByHeartRate() {
        XCTAssertNotNil(guide(4))
        XCTAssertNil(guide(4, seconds: 60))
        XCTAssertNil(EffortGuide(WorkoutPlan.steps(for: [.init(label: "Plank", exerciseId: "plank", durationS: 300, targetRpe: 5)])[0]))
    }

    func testAnEasyRunSaysSoOnlyAfterAWhileOutside() throws {
        var g = try XCTUnwrap(guide(4))
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func at(_ s: Double, _ rate: Double) -> EffortGuide.Drift? { g.update(rate: rate, max: 190, spent: s, now: t0 + s) }
        XCTAssertNil(at(60, 170), "still settling")
        XCTAssertNil(at(130, 150))
        XCTAssertNil(at(140, 150))
        XCTAssertEqual(at(151, 150), .tooHard)
        XCTAssertNil(at(180, 150), "not again right away")
        XCTAssertEqual(at(200, 125), .back)
        XCTAssertNil(at(210, 125))
        XCTAssertNil(at(220, 90), "slower than easy is fine")
        XCTAssertEqual(g.words(rate: 125, max: 190), "Easy, right where it should be")
        XCTAssertEqual(g.words(rate: 150, max: 190), "Ease off a little")
    }
}
