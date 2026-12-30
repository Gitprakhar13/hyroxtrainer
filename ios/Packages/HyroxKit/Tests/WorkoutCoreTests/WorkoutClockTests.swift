import XCTest
@testable import HyroxCore
@testable import WorkoutCore

/// Splits: the time each step took, and what gets saved with the workout.
final class WorkoutClockTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let block = UUID()

    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    /// Run 1 km, changeover, sled push 50 m.
    private func makeClock() -> WorkoutClock {
        clock([.init(label: "Run 1", exerciseId: "run", distanceM: 1000, blockId: block),
               .init(label: "Sled push", exerciseId: "sled_push", distanceM: 50, loadKg: 152)])
    }

    private func clock(_ parts: [WorkoutPlan.Part]) -> WorkoutClock {
        var plan = WorkoutPlan(sample: SamplePlan.racer().today)
        plan.steps = WorkoutPlan.steps(for: parts, raceLike: true)
        return WorkoutClock(plan: plan, now: t0)
    }

    func testSplitsLeaveOutPausesAndAddUpToTheTotal() {
        var c = makeClock()
        c.togglePause(now: at(100))
        c.togglePause(now: at(160))
        c.advance(now: at(360))     // run: 300 s of running, 60 s paused
        c.advance(now: at(385))     // changeover: 25 s
        c.finish(now: at(485))      // sled: 100 s
        XCTAssertEqual(c.splits.map(\.seconds), [300, 25, 100])
        XCTAssertEqual(c.elapsed(at: at(9999)), 425)
        c.finish(now: at(600))
        XCTAssertEqual(c.splits.count, 3, "finishing twice saves the last step once")
    }

    func testNextWhilePausedDoesNotCountThePause() {
        var c = makeClock()
        c.togglePause(now: at(200))
        c.advance(now: at(500))
        XCTAssertEqual(c.splits.map(\.seconds), [200])
        XCTAssertFalse(c.isPaused)
        XCTAssertEqual(c.spent(at: at(510)), 10)
    }

    func testBackAfterAnEarlyNextCarriesOnWithTheSameStep() {
        var c = makeClock()
        XCTAssertFalse(c.canGoBack, "nothing before the first step")
        c.goBack(now: at(5))
        XCTAssertEqual(c.current, 0)
        c.advance(now: at(200))     // pressed too early
        c.goBack(now: at(204))
        XCTAssertEqual(c.current, 0)
        XCTAssertEqual(c.spent(at: at(204)), 204)
        c.advance(now: at(300))
        XCTAssertEqual(c.splits.map(\.seconds), [300], "one split for the step, as if Next was pressed once")
        XCTAssertEqual(c.elapsed(at: at(300)), 300)
    }

    func testBackToATimedStepThatRanOutStartsItOver() {
        var c = clock([.init(label: "Jog", exerciseId: "run", sets: 2, durationS: 60, notes: "Walk 90 s after each jog")])
        XCTAssertTrue(c.catchUp(to: at(70)))    // 10 s into the walk
        c.goBack(now: at(70))
        XCTAssertEqual(c.current, 0)
        XCTAssertEqual(c.spent(at: at(70)), 0)
        XCTAssertFalse(c.catchUp(to: at(71)), "it doesn't move straight on again")
    }

    func testBackWhilePausedLeavesThePauseOut() {
        var c = makeClock()
        c.advance(now: at(100))
        c.togglePause(now: at(110))
        c.goBack(now: at(500))
        XCTAssertFalse(c.isPaused)
        XCTAssertEqual(c.spent(at: at(500)), 110)
    }

    func testResultsCarryOrderDoseAndPace() {
        var c = makeClock()
        c.advance(now: at(300))
        c.advance(now: at(325))
        c.finish(now: at(425))
        XCTAssertEqual(c.results, [
            BlockResult(blockId: block, exerciseId: "run", kind: .work, position: 0, distanceM: 1000, durationS: 300, paceSKm: 300),
            BlockResult(kind: .changeover, position: 1, durationS: 25),
            BlockResult(exerciseId: "sled_push", kind: .work, position: 2, distanceM: 50, durationS: 100, loadKg: 152),
        ])
    }

    func testEndingPartwayKeepsTheTimeButNotTheDistance() {
        var c = makeClock()
        c.finish(now: at(200), completed: false)
        XCTAssertEqual(c.results, [BlockResult(blockId: block, exerciseId: "run", kind: .work, position: 0, durationS: 200)])
    }

    func testSkippedStepsAndRestsAreNotSaved() {
        var c = clock([.init(label: "Squat", exerciseId: "back_squat", sets: 2, reps: 5)])
        c.advance(now: at(40))      // set 1
        c.advance(now: at(100))     // rest
        c.finish(now: at(101))      // set 2 skipped
        XCTAssertEqual(c.results.map(\.durationS), [40])
        XCTAssertEqual(c.results.first?.reps, 5)
        XCTAssertEqual(c.results.first?.round, 1)
    }

    func testTimedStepsThatRanOutWhileAsleepGetTheirPlannedTime() {
        var c = clock([.init(label: "Jog", exerciseId: "run", sets: 2, durationS: 60, notes: "Walk 90 s after each jog"),
                       .init(label: "Plank", exerciseId: "plank", durationS: 45)])
        XCTAssertTrue(c.catchUp(to: at(230)))   // 60 + 90 + 60, then 20 s into the changeover
        XCTAssertEqual(c.splits.map(\.seconds), [60, 90, 60])
        XCTAssertEqual(c.step.kind, .changeover)
        XCTAssertEqual(c.spent(at: at(230)), 20)
    }

    func testNoMoreThanTheServerTakes() {
        var c = clock([.init(label: "Burpee", exerciseId: "burpee", sets: 120, reps: 1)])
        var t = 0.0
        while !c.isLast { t += 5; c.advance(now: at(t)) }
        c.finish(now: at(t + 5))
        XCTAssertEqual(c.results.count, 100)
    }

    func testWristTapsOfATimedStepAndItsRest() {
        var c = clock([.init(label: "Jog", exerciseId: "run", sets: 2, durationS: 60, notes: "Walk 90 s after each jog")])
        XCTAssertEqual(c.cues.map(\.cue), [.halfway, .countdown, .countdown, .countdown, .stepEnd])
        XCTAssertEqual(c.cues.map(\.at), [at(30), at(57), at(58), at(59), at(60)])
        XCTAssertTrue(c.catchUp(to: at(60)))
        XCTAssertEqual(c.cues.map(\.cue), [.restEnding, .countdown, .countdown, .countdown, .stepEnd])
        XCTAssertEqual(c.cues.first?.at, at(140), "ten seconds before the walk ends")
        c.togglePause(now: at(100))
        XCTAssertTrue(c.cues.isEmpty, "quiet while paused")
        c.togglePause(now: at(130))
        XCTAssertEqual(c.cues.last?.at, at(180), "moved by the pause")
    }

    func testNoCountdownOnAStepWithoutAClock() {
        XCTAssertTrue(makeClock().cues.isEmpty)
        // A counted set only asks once, long after it should be done.
        let squats = clock([.init(label: "Squat", exerciseId: "back_squat", reps: 30)])
        XCTAssertEqual(squats.cues.map(\.cue), [.nudge])
        XCTAssertEqual(squats.cues.map(\.at), [at(180)])
        XCTAssertEqual(clock([.init(label: "Squat", exerciseId: "back_squat", reps: 5)]).cues.map(\.at), [at(60)])
    }

    func testMoreRestMovesTheEndAndItsCues() {
        var c = clock([.init(label: "Squat", exerciseId: "back_squat", sets: 2, reps: 5)])
        c.addTime(30)
        XCTAssertNil(c.step.seconds, "a counted set has no clock to add to")
        c.advance(now: at(40))
        c.addTime(30)
        XCTAssertEqual(c.stepEndsAt, at(40 + 75 + 30))
        XCTAssertEqual(c.cues.first?.at, at(135))
        XCTAssertFalse(c.catchUp(to: at(120)))
        XCTAssertTrue(c.catchUp(to: at(146)))
    }

    func testRepsCanBePutRightInTheRest() throws {
        var c = clock([.init(label: "Squat", exerciseId: "back_squat", sets: 2, reps: 30)])
        XCTAssertNil(c.lastCounted, "nothing done yet")
        c.advance(now: at(40))
        let set = try XCTUnwrap(c.lastCounted)
        XCTAssertEqual(c.reps(of: set), 30)
        c.setReps(24, of: set)
        // Kept when the app closes in between.
        c = try JSONDecoder().decode(WorkoutClock.self, from: JSONEncoder().encode(c))
        c.advance(now: at(100))
        XCTAssertNil(c.lastCounted, "not while the next set is on")
        c.finish(now: at(140))
        XCTAssertEqual(c.lastCounted, 2, "the last set, on the finish screen")
        XCTAssertEqual(c.results.map(\.reps), [24, 30])
    }

    func testSkippedOrTimedStepsHaveNoRepsToCorrect() {
        var c = clock([.init(label: "Squat", exerciseId: "back_squat", sets: 2, reps: 5)])
        c.advance(now: at(1))
        XCTAssertNil(c.lastCounted)
        var plank = clock([.init(label: "Plank", exerciseId: "plank", sets: 2, durationS: 45)])
        plank.advance(now: at(45))
        XCTAssertNil(plank.lastCounted)
    }
}
