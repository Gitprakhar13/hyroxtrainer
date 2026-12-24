import XCTest
import WorkoutActivity
import WorkoutCore
@testable import AppFeature
@testable import HyroxCore

/// The workout clock behind the screen and the lock screen Live Activity.
@MainActor
final class WorkoutRunTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded())
    private var updates: [WorkoutActivityAttributes.ContentState] = []
    private var cues: [[WorkoutMirror.Cue]] = []

    /// Warm-up 10:00, rest 0:30, the session, rest 0:30, cool-down 10:00.
    private func makeRun() -> WorkoutRun {
        updates = []
        cues = []
        let mirror = WorkoutMirror(start: { _, _ in }, update: { [weak self] in self?.updates.append($0) },
                                   end: {}, schedule: { [weak self] in self?.cues.append($0) })
        return WorkoutRun(plan: WorkoutPlan(sample: SamplePlan.racer().today), now: t0, mirror: mirror)
    }

    func testLockScreenNextMovesOneStepAndUpdatesTheActivity() {
        let run = makeRun()
        run.handle(.next(step: 0), now: t0.addingTimeInterval(60))
        XCTAssertEqual(run.current, 1)
        XCTAssertEqual(updates.last?.step, 1)
        XCTAssertEqual(updates.last?.title, "Breathe")
        XCTAssertEqual(updates.last?.look, .rest)
        XCTAssertEqual(updates.last?.stepStartedAt, t0.addingTimeInterval(60))
    }

    func testBackUpdatesTheLockScreenToo() {
        let run = makeRun()
        run.advance(now: t0.addingTimeInterval(60))
        run.goBack(now: t0.addingTimeInterval(65))
        XCTAssertEqual(run.current, 0)
        XCTAssertEqual(updates.last?.step, 0)
        XCTAssertEqual(updates.last?.stepStartedAt, t0)
    }

    func testLatePressDoesNotSkipAStepTheClockAlreadyPassed() {
        let run = makeRun()
        // The lock screen still showed the warm-up (step 0) when Next was
        // pressed, but the warm-up and the rest after it already ran out.
        run.handle(.next(step: 0), now: t0.addingTimeInterval(600 + 10))
        XCTAssertEqual(run.current, 1, "caught up to the rest, and Next for step 0 is already done")
        XCTAssertEqual(run.remaining(of: run.step, at: t0.addingTimeInterval(610)), 20)
    }

    func testPauseFromTheLockScreenFreezesBothClocks() {
        let run = makeRun()
        run.handle(.togglePause(step: 0), now: t0.addingTimeInterval(100))
        XCTAssertTrue(run.isPaused)
        let paused = updates.last!
        XCTAssertEqual(paused.pausedAt, t0.addingTimeInterval(100))
        XCTAssertNil(paused.runningRange)
        XCTAssertEqual(paused.remaining(at: t0.addingTimeInterval(500)), 500)
        XCTAssertEqual(paused.elapsed(at: t0.addingTimeInterval(500)), 100)

        // Resume 5 minutes later: the clocks pick up where they stopped.
        run.handle(.togglePause(step: 0), now: t0.addingTimeInterval(400))
        let resumed = updates.last!
        XCTAssertNil(resumed.pausedAt)
        XCTAssertEqual(resumed.remaining(at: t0.addingTimeInterval(400)), 500)
        XCTAssertEqual(resumed.elapsed(at: t0.addingTimeInterval(400)), 100)
        XCTAssertEqual(resumed.runningRange?.upperBound, t0.addingTimeInterval(900))
    }

    func testFinishOnTheLastStepStopsTheClockAndAsksTheScreenToSummarise() {
        let run = makeRun()
        let last = run.plan.steps.count - 1
        for i in 0..<last { run.handle(.next(step: i), now: t0.addingTimeInterval(Double(i + 1))) }
        XCTAssertTrue(run.isLast)
        XCTAssertTrue(updates.last!.isLast)
        XCTAssertNil(updates.last!.upNext)
        run.handle(.next(step: last), now: t0.addingTimeInterval(120))
        XCTAssertTrue(run.finishRequested)
        XCTAssertTrue(updates.last!.isFinished)
        XCTAssertEqual(run.elapsed(at: t0.addingTimeInterval(9999)), 120)
    }

    func testCuesOnlyWhileLockedAndRunning() {
        let run = makeRun()
        XCTAssertTrue(run.cues(from: t0).isEmpty)
        run.setBackground(true)
        let locked = cues.last!
        // Every timed step from here: warm-up end, rest end, ... up to the last step.
        XCTAssertEqual(locked.first?.at, t0.addingTimeInterval(600))
        XCTAssertEqual(locked.first?.title, "Breathe now")
        XCTAssertEqual(locked.count, run.plan.steps.count - 1)
        run.togglePause(now: t0.addingTimeInterval(5))
        XCTAssertEqual(cues.last, [])
        run.togglePause(now: t0.addingTimeInterval(10))
        run.setBackground(false)
        XCTAssertEqual(cues.last, [])
    }
}
