import XCTest
@testable import HyroxCore
@testable import WorkoutCore

/// The words of the guide, for someone who never looks at the phone.
final class WorkoutVoiceTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func clock(_ parts: [WorkoutPlan.Part], raceLike: Bool = false) -> WorkoutClock {
        var plan = WorkoutPlan(sample: SamplePlan.racer().today)
        plan.steps = WorkoutPlan.steps(for: parts, raceLike: raceLike)
        return WorkoutClock(plan: plan, now: t0)
    }

    func testAStrengthWorkoutIsSaidStepByStep() {
        var c = clock([.init(label: "Goblet squat", exerciseId: "goblet_squat", sets: 2, reps: 30, loadKg: 16),
                       .init(label: "Plank", exerciseId: "plank", durationS: 45)])
        XCTAssertEqual(c.startLine(.full), "Goblet squat. 30 reps, 16 kilos. Hold one dumbbell at your chest, sit deep, stand up.")
        XCTAssertEqual(c.line(for: .nudge, .full), "Take your time. Press Done when you finish.")
        c.advance(now: t0 + 60)
        XCTAssertEqual(c.startLine(.full), "Done. Rest, 1 minute 15 seconds.")
        XCTAssertEqual(c.line(for: .restEnding, .full), "Ten seconds. Set 2 of 2.")
        c.advance(now: t0 + 135)
        XCTAssertEqual(c.startLine(.full), "Go.", "the how-to is only for the first set")
        c.advance(now: t0 + 200)
        XCTAssertEqual(c.startLine(.full), "Done. Rest, 30 seconds.")
        XCTAssertEqual(c.line(for: .restEnding, .key), "Next, Plank. 45 seconds.")
        c.advance(now: t0 + 230)
        XCTAssertEqual(c.startLine(.key), "Go.")
        XCTAssertEqual(c.line(for: .halfway, .full), "Halfway.")
        XCTAssertNil(c.line(for: .halfway, .key))
        XCTAssertNil(c.line(for: .countdown, .full), "vibration, no words")
    }

    func testAChangeoverSaysWhereToGo() {
        var c = clock([.init(label: "Run 1", exerciseId: "run", distanceM: 1000),
                       .init(label: "Farmers carry", exerciseId: "farmers_carry", distanceM: 200, loadKg: 24)], raceLike: true)
        XCTAssertEqual(c.startLine(.key), "Run 1. 1 kilometer.")
        c.advance(now: t0 + 300)
        XCTAssertEqual(c.startLine(.full), "Done. Next, Farmers carry. 200 meters, 24 kilos in each hand. Press Go when you're there.")
    }

    func testAnEasyRunUsesTheTalkTest() {
        let c = clock([.init(label: "Easy run", exerciseId: "run", durationS: 1800, targetRpe: 4)])
        XCTAssertEqual(c.startLine(.full), "Easy run. 30 minutes. You should be able to talk in full sentences.")
    }

    func testOffSaysNothing() {
        let c = clock([.init(label: "Plank", exerciseId: "plank", durationS: 45)])
        XCTAssertNil(c.startLine(.off))
        XCTAssertNil(c.line(for: .halfway, .off))
        XCTAssertNil(WorkoutClock.finishLine(.off))
    }
}
