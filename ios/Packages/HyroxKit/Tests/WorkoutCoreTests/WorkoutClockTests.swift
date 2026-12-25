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
        XCTAssertEqual(c.cues.map(\.cue), [.countdown, .countdown, .countdown, .stepEnd])
        XCTAssertEqual(c.cues.map(\.at), [at(57), at(58), at(59), at(60)])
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
    }
}
