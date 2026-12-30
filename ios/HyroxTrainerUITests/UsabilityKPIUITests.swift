import XCTest

/// Usability KPIs, measured on the real screens (design/usability-kpis.md).
/// Each one prints "KPI <name>: <value> (target <target>)" and fails when the
/// screen needs more taps or swipes than its target. When a screen gets
/// better, tighten the target in the same pull request.
final class UsabilityKPIUITests: XCTestCase {
    private var app: XCUIApplication!

    private enum Target {
        static let exercisesVisibleOnToday = 5
        static let swipesToLastExercise = 0
        static let swipesToLastSessionOfTheWeek = 0
        static let daysVisibleOnPlan = 7
        static let tapsToStartWorkout = 1
        static let tapsToASessionNextWeek = 3
        static let tapsToUndoAnEarlyNext = 1
    }

    override func setUp() {
        continueAfterFailure = false
    }

    func testTodayShowsTheWorkout() {
        checkTheWorkoutShows("usability")
    }

    /// Recovery and the coach's offer must not push the workout down.
    func testTodayShowsTheWorkoutWithHealthConnected() {
        checkTheWorkoutShows("recoveryGood")
    }

    private func checkTheWorkoutShows(_ scenario: String) {
        launch(scenario)
        let start = startButton
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        settle()
        let exercises = element("Step 1.").exists ? (1...5).map { element("Step \($0).") } : []
        XCTAssertEqual(exercises.count, 5, "the workout has five exercises")
        report("Exercises visible when Today opens", exercises.filter { isFullyVisible($0, above: start) }.count,
               atLeast: Target.exercisesVisibleOnToday)
        report("Swipes to the last exercise on Today", swipes(to: exercises[4]), atMost: Target.swipesToLastExercise)
    }

    func testStartWorkoutIsAlwaysOnScreen() {
        launch("usabilityInvite")
        XCTAssertTrue(startButton.waitForExistence(timeout: 10))
        XCTAssertTrue(element("invited you").waitForExistence(timeout: 5))
        settle()
        report("Start Workout visible when Today opens, with an invite", isFullyVisible(startButton) ? 1 : 0, atLeast: 1)
        for _ in 0..<3 { app.swipeUp() }
        settle()
        report("Start Workout visible at the end of Today", isFullyVisible(startButton) ? 1 : 0, atLeast: 1)
    }

    func testStartingTodaysWorkoutTakesOneTap() {
        launch("usability")
        XCTAssertTrue(startButton.waitForExistence(timeout: 10))
        startButton.tap()
        XCTAssertTrue(app.buttons["End workout"].waitForExistence(timeout: 5))
        report("Taps to start today's workout", 1, atMost: Target.tapsToStartWorkout)
    }

    func testComingBackShowsTheWorkoutAtOnce() {
        launch("usability")
        XCTAssertTrue(startButton.waitForExistence(timeout: 10))
        startButton.tap()
        XCTAssertTrue(app.buttons["End workout"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        // iOS is still zooming the app in for a moment.
        let deadline = Date.now.addingTimeInterval(1)
        while !app.buttons["End workout"].isHittable, Date.now < deadline { usleep(50_000) }
        report("Workout controls usable on returning to the app", app.buttons["End workout"].isHittable ? 1 : 0, atLeast: 1)
    }

    func testAnEarlyNextTakesOneTapToUndo() {
        launch("usability")
        XCTAssertTrue(startButton.waitForExistence(timeout: 10))
        startButton.tap()
        let back = app.buttons["Previous step"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertFalse(back.isEnabled, "nothing before the first step")
        // The button says what it does: Skip on a timed step, Done on any other.
        app.buttons.matching(NSPredicate(format: "label IN {'Skip', 'Done'}")).firstMatch.tap()
        XCTAssertTrue(back.isEnabled)
        back.tap()
        XCTAssertFalse(back.isEnabled, "back on the first step")
        report("Taps to undo an early Next", 1, atMost: Target.tapsToUndoAnEarlyNext)
    }

    func testPlanShowsTheWeek() {
        launch("usability")
        openPlan()
        let days = app.descendants(matching: .any).matching(identifier: "planDay")
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5))
        settle()
        let rows = days.allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(rows.count, 7, "rest days are listed too")
        report("Days of the week fully visible when Plan opens", rows.filter { isFullyVisible($0) }.count,
               atLeast: Target.daysVisibleOnPlan)
        report("Swipes to the last session of the week on Plan", swipes(to: rows[rows.count - 1]),
               atMost: Target.swipesToLastSessionOfTheWeek)
    }

    func testASessionNextWeekIsThreeTapsAway() {
        launch("usability")
        openPlan()
        app.buttons["Next week"].tap()
        let session = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Station work")).firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 5))
        session.tap()
        XCTAssertTrue(element("Sled push").waitForExistence(timeout: 5))
        report("Taps to a session next week", 3, atMost: Target.tapsToASessionNextWeek)
    }

    // MARK: Measuring

    private func launch(_ scenario: String) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTest", scenario]
        app.launch()
    }

    private func openPlan() {
        let plan = app.tabBars.buttons["Plan"].firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        plan.tap()
    }

    private var startButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Start Workout")).firstMatch
    }

    /// Anything whose spoken label contains `text`.
    private func element(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Cards rise in on launch: wait until they rest.
    private func settle() { Thread.sleep(forTimeInterval: 1.5) }

    /// Fully on screen, above the tab bar or above `cover`.
    private func isFullyVisible(_ element: XCUIElement, above cover: XCUIElement? = nil) -> Bool {
        guard element.exists, !element.frame.isEmpty else { return false }
        return element.frame.minY >= 0 && element.frame.maxY <= (cover ?? app.tabBars.firstMatch).frame.minY
    }

    private func swipes(to element: XCUIElement, limit: Int = 6) -> Int {
        var count = 0
        while !isFullyVisible(element) && count < limit {
            app.swipeUp()
            settle()
            count += 1
        }
        return count
    }

    private func report(_ name: String, _ value: Int, atLeast target: Int, file: StaticString = #filePath, line: UInt = #line) {
        print("KPI \(name): \(value) (target \(target) or more)")
        XCTAssertGreaterThanOrEqual(value, target, name, file: file, line: line)
    }

    private func report(_ name: String, _ value: Int, atMost target: Int, file: StaticString = #filePath, line: UInt = #line) {
        print("KPI \(name): \(value) (target \(target) or fewer)")
        XCTAssertLessThanOrEqual(value, target, name, file: file, line: line)
    }
}
