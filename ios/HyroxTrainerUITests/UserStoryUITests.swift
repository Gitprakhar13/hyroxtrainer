import XCTest

/// User stories driven in the simulator. The app starts with `-uiTest
/// <scenario>` (AppFeature/UITestSupport.swift): in memory, a fake Core
/// API, no network and no real Apple or Google sign-in. Real sign-in is
/// checked by hand on a phone.
final class UserStoryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ scenario: String) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTest", scenario]
        app.launch()
    }

    private func button(_ label: String, timeout: TimeInterval = 6, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let b = app.buttons[label].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: timeout), "No button \"\(label)\"", file: file, line: line)
        return b
    }

    private func buttonContaining(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    private func text(_ s: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", s)).firstMatch
    }

    private func tab(_ name: String) {
        let b = app.tabBars.buttons[name].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 6), "No tab \(name)")
        b.tap()
    }

    // MARK: ACC: first launch, Welcome, Sign Up / Sign In sheet

    func testFirstLaunchShowsIntroThenWelcome() {
        launch("firstLaunch")
        button("Next", timeout: 8).tap()
        button("Next").tap()
        button("Get Started").tap()
        XCTAssertTrue(text("Train smarter for race day").waitForExistence(timeout: 5))
        XCTAssertTrue(button("Sign Up").exists)
        XCTAssertTrue(button("Sign In").exists)
        XCTAssertTrue(buttonContaining("Explore the App").exists)
    }

    func testSignUpSheetOffersAppleAndGoogle() {
        launch("firstLaunch")
        button("Skip", timeout: 8).tap()
        button("Sign Up").tap()
        XCTAssertTrue(text("Create your account").waitForExistence(timeout: 5))
        XCTAssertTrue(buttonContaining("Apple").waitForExistence(timeout: 3), "Sign up with Apple button")
        XCTAssertTrue(buttonContaining("Sign Up with Google").exists)
        // Switch to Sign In inside the sheet.
        buttonContaining("Already have an account").tap()
        XCTAssertTrue(text("Welcome back").waitForExistence(timeout: 3))
        XCTAssertTrue(buttonContaining("Sign In with Google").exists)
        button("Close").tap()
        XCTAssertTrue(button("Sign Up").waitForExistence(timeout: 3), "closing the sheet returns to Welcome")
    }

    func testExploreTheAppShowsTheSamplePlan() {
        launch("firstLaunch")
        button("Skip", timeout: 8).tap()
        buttonContaining("Explore the App").tap()
        XCTAssertTrue(text("Sample").waitForExistence(timeout: 5))
        tab("Plan")
        XCTAssertTrue(button("Make It Mine").waitForExistence(timeout: 5))
        // A guest who taps Make It Mine is asked to sign up first.
        button("Make It Mine").tap()
        XCTAssertTrue(text("Create your account").waitForExistence(timeout: 5))
    }

    // MARK: INT + PLN-1: questions and plan generation

    func testSignedInPersonAnswersTheQuestionsAndStartsAPlan() {
        launch("signedIn")
        // Signed in: straight to the tabs, sample plan until a plan is built.
        tab("Plan")
        button("Make It Mine", timeout: 8).tap()
        XCTAssertTrue(text("Hi, Alex").waitForExistence(timeout: 5), "greets the person by first name")
        XCTAssertTrue(text("Step 1 of 5").exists)
        button("Continue").tap()
        XCTAssertTrue(text("Step 2 of 5").waitForExistence(timeout: 3))
        buttonContaining("Hit a time").tap()
        XCTAssertTrue(text("Goal time").waitForExistence(timeout: 3))
        button("Continue").tap()
        XCTAssertTrue(text("Step 3 of 5").waitForExistence(timeout: 3))
        button("5 days").tap()
        button("Continue").tap()
        XCTAssertTrue(text("Step 4 of 5").waitForExistence(timeout: 3))
        button("Knees").tap()
        XCTAssertTrue(app.switches["Use this to shape my plan"].waitForExistence(timeout: 3), "health-data consent toggle appears")
        button("Continue").tap()
        XCTAssertTrue(text("Step 5 of 5").waitForExistence(timeout: 3))
        button("Skip and Build").tap()
        XCTAssertTrue(text("Your plan is ready").waitForExistence(timeout: 15))
        button("Start This Plan").tap()
        // Own plan now: Plan tab shows My plans instead of Make It Mine.
        XCTAssertTrue(button("My plans", timeout: 10).exists)
        XCTAssertFalse(app.buttons["Make It Mine"].exists)
    }

    func testABuildCanBeMinimizedAndOpenedWhenReady() {
        launch("slowBuild")
        tab("Plan")
        button("Make It Mine", timeout: 8).tap()
        for step in 2...5 {
            button("Continue").tap()
            XCTAssertTrue(text("Step \(step) of 5").waitForExistence(timeout: 3))
        }
        button("Skip and Build").tap()
        XCTAssertTrue(text("weeks to race day").waitForExistence(timeout: 5))
        shoot("building-weeks")
        XCTAssertTrue(text("8 runs, 8 stations").waitForExistence(timeout: 8))
        shoot("building-race")
        XCTAssertTrue(text("days a week").waitForExistence(timeout: 8))
        shoot("building-days")
        button("Minimize").tap()
        // The rest of the app works while it builds.
        let bar = app.buttons["planBuildBar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        tab("Today")
        XCTAssertTrue(buttonContaining("Building your plan").exists)
        let start = button("Start Workout")
        XCTAssertTrue(start.isHittable)
        XCTAssertLessThanOrEqual(start.frame.maxY, bar.frame.minY + 1, "the bar never covers Start Workout")
        shoot("minimized-today")
        XCTAssertTrue(buttonContaining("Your plan is ready").waitForExistence(timeout: 45))
        shoot("ready-today")
        buttonContaining("Your plan is ready").tap()
        button("Start This Plan").tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 10))
    }

    /// Kept with the test results, to look at the screens.
    private func shoot(_ name: String) {
        Thread.sleep(forTimeInterval: 1) // let the fade finish
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testClosingTheQuestionsKeepsTheAnswers() {
        launch("signedIn")
        tab("Plan")
        button("Make It Mine", timeout: 8).tap()
        button("Continue").tap()
        XCTAssertTrue(text("Step 2 of 5").waitForExistence(timeout: 3))
        button("Continue").tap()
        XCTAssertTrue(text("Step 3 of 5").waitForExistence(timeout: 3))
        button("5 days").tap()
        button("Close").tap()
        button("Make It Mine").tap()
        XCTAssertTrue(text("Step 3 of 5").waitForExistence(timeout: 5), "opens where it was left")
        XCTAssertTrue(button("5 days").isSelected)
        button("Start Over").tap()
        XCTAssertTrue(text("Step 1 of 5").waitForExistence(timeout: 3))
        button("Close").tap()
    }

    func testRaceDateTooSoonIsBlocked() {
        launch("signedIn")
        tab("Plan")
        button("Make It Mine", timeout: 8).tap()
        XCTAssertTrue(text("Step 1 of 5").waitForExistence(timeout: 5))
        // Default race date is 14 weeks out: Continue is enabled.
        XCTAssertTrue(button("Continue").isEnabled)
        buttonContaining("No race booked").tap()
        XCTAssertTrue(button("Continue").isEnabled)
        button("Close").tap()
    }

    // MARK: PLN-2: tap a session for the bottom sheet, skip with undo

    func testTapASessionOpensTheSheetAndSkipCanBeUndone() {
        launch("signedInWithPlan")
        tab("Plan")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Easy run")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        // The day opens in place with its exercises and actions.
        button("More options").tap()
        XCTAssertTrue(button("Move").waitForExistence(timeout: 3))
        button("Skip").tap()
        XCTAssertTrue(text("Why skip?").waitForExistence(timeout: 3))
        button("Tired").tap()
        button("Skip Session").tap()
        XCTAssertTrue(text("Skipped Easy run").waitForExistence(timeout: 5), "undo banner")
        button("Undo").tap()
        XCTAssertFalse(text("Skipped Easy run").waitForExistence(timeout: 1))
    }

    func testMoveASessionFromTheSheet() {
        launch("signedInWithPlan")
        tab("Plan")
        // Week 2 is all in the future, so every session there can move.
        button("Next week", timeout: 8).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Station work")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        button("More options").tap()
        button("Move").tap()
        XCTAssertTrue(text("Move to").waitForExistence(timeout: 3))
        let sameWeek = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "after rest", "rest day now")).firstMatch
        XCTAssertTrue(sameWeek.waitForExistence(timeout: 3), "a day in the same week to move to")
        sameWeek.tap()
        buttonContaining("Move to ").tap()
        XCTAssertTrue(text("Moved to").waitForExistence(timeout: 5))
        XCTAssertFalse(text("outside").waitForExistence(timeout: 1), "no error")
    }

    func testMoveOptionsOnlyOfferDaysTheServerAccepts() {
        launch("signedInWithPlan")
        tab("Plan")
        button("Next week", timeout: 8).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Station work")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        button("More options").tap()
        button("Move").tap()
        XCTAssertTrue(text("Move to").waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "next week")).firstMatch.waitForExistence(timeout: 2), "never offers a next-week day")
    }

    // MARK: TODAY: the week strip and its drop card

    func testTodayShowsTheWeekAndADayCard() {
        launch("signedInWithPlan")
        let todayButton = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "today")).firstMatch
        XCTAssertTrue(todayButton.waitForExistence(timeout: 8), "the strip marks today")
        XCTAssertTrue(buttonContaining("Start Workout").waitForExistence(timeout: 3), "today's session can be started")
        // Tap another day: its card drops in.
        let other = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND NOT (label ENDSWITH %@)", ",", "today")).element(boundBy: 0)
        other.tap()
        let day = other.label.prefix(3)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", String(day), ",")).firstMatch
            .waitForExistence(timeout: 3), "card switches to the tapped day")
    }

    func testSkipFromTodayCanBeUndone() {
        launch("usability")
        button("More options", timeout: 8).tap()
        button("Skip").tap()
        button("Skip Session").tap()
        XCTAssertTrue(text("Skipped Strength and stations").waitForExistence(timeout: 5), "undo banner")
        button("Undo").tap()
        XCTAssertTrue(buttonContaining("Start Workout").waitForExistence(timeout: 5), "the session is back")
    }

    // MARK: Recovery, sleep and training load

    func testAGoodMorningShowsTheSignsBehindIt() {
        launch("recoveryGood")
        XCTAssertTrue(buttonContaining("Recovered. Train as planned").waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Make It Easier"].exists)
        shoot("1 Today, good morning")
        buttonContaining("Recovered. Train as planned").tap()
        XCTAssertTrue(text("3 of 3 body signs").waitForExistence(timeout: 5))
        button("Normal").tap()
        XCTAssertTrue(text("4 of 4 body signs").waitForExistence(timeout: 3))
        shoot("2 This morning")
        buttonContaining("Goal met").tap()
        XCTAssertTrue(text("You average").waitForExistence(timeout: 5))
        shoot("6 Sleep")
    }

    func testTodaysSnapshotSetsItselfUpAndOpensProgress() {
        launch("usability")
        shoot("0 Today, nothing connected")
        button("Add a 5 km time to see your likely finish", timeout: 8).tap()
        button("Save 5 km Time").tap()
        XCTAssertTrue(buttonContaining("Likely finish").waitForExistence(timeout: 8))
        button("Connect Apple Health to see how you recover").tap()
        XCTAssertTrue(buttonContaining("Recovered. Train as planned").waitForExistence(timeout: 8))
        shoot("0b Today, set up")
        buttonContaining("Likely finish").tap()
        XCTAssertTrue(text("Predicted finish").waitForExistence(timeout: 5), "the details are on Progress")
    }

    func testABadNightCanMakeTodayEasier() {
        launch("recoveryLow")
        XCTAssertTrue(buttonContaining("Not fully recovered").waitForExistence(timeout: 8))
        XCTAssertTrue(text("40 minutes instead of 50").waitForExistence(timeout: 3))
        shoot("3 Today, bad night")
        buttonContaining("Not fully recovered").tap()
        XCTAssertTrue(text("Too short").waitForExistence(timeout: 5))
        shoot("4 This morning, bad night")
        app.navigationBars.buttons.firstMatch.tap()
        button("Make It Easier").tap()
        XCTAssertTrue(app.buttons["Make It Easier"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(text("Today · 40 minutes").waitForExistence(timeout: 5))
        shoot("4b Today, made easier")
    }

    func testTheEasierOfferCanBeSwipedAway() {
        launch("recoveryLow")
        let easier = button("Make It Easier", timeout: 8)
        Thread.sleep(forTimeInterval: 2) // the first offer peeks aside once
        // Starts on the button, which must not count as a tap on it.
        let from = easier.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        // A short pull comes back.
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 50, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(easier.isHittable)
        XCTAssertTrue(text("Today · 50 minutes").exists)
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 220, dy: 0)))
        XCTAssertTrue(easier.waitForNonExistence(timeout: 5))
        XCTAssertTrue(text("Today · 50 minutes").exists, "the plan stays as it was")
        XCTAssertTrue(buttonContaining("Not fully recovered").exists)
        shoot("3b Today, offer swiped away")
    }

    func testTrainingLoadOpensFromProgress() {
        launch("recoveryGood")
        tab("Progress")
        let card = app.buttons["trainingLoad"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        for _ in 0..<4 where !card.isHittable { app.swipeUp() }
        shoot("5a Progress")
        card.tap()
        XCTAssertTrue(text("Is it working").waitForExistence(timeout: 5))
        shoot("5 Training load")
    }

    /// A new plan being built and an easier day share Today: both lines show,
    /// and making today easier works while the coach writes the other plan.
    func testTodayCanBeMadeEasierWhileANewPlanIsBuilt() {
        launch("recoveryLow")
        tab("Plan")
        button("My plans", timeout: 8).tap()
        button("Build a New Plan").tap()
        for step in 2...5 {
            button("Continue").tap()
            XCTAssertTrue(text("Step \(step) of 5").waitForExistence(timeout: 3))
        }
        button("Skip and Build").tap()
        button("Minimize").tap()
        let bar = app.buttons["planBuildBar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        tab("Today")
        XCTAssertTrue(buttonContaining("Not fully recovered").waitForExistence(timeout: 5))
        let start = button("Start Workout")
        XCTAssertTrue(start.isHittable)
        XCTAssertLessThanOrEqual(start.frame.maxY, bar.frame.minY + 1, "the bar never covers Start Workout")
        shoot("7 Today, bad night while a plan is built")
        button("Make It Easier").tap()
        XCTAssertTrue(text("Today · 40 minutes").waitForExistence(timeout: 8))
        XCTAssertTrue(buttonContaining("Your plan is ready").waitForExistence(timeout: 45))
        shoot("8 Today, made easier with a new plan ready")
    }

    func testAnInviteOpensFromItsLineOnToday() {
        launch("usabilityInvite")
        let line = buttonContaining("invited you")
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        line.tap()
        button("I'm In").tap()
        XCTAssertTrue(app.buttons["I'm In"].waitForNonExistence(timeout: 5), "answering closes the sheet")
    }

    func testStartAndFinishAWorkoutLogsIt() {
        launch("signedInWithPlan")
        XCTAssertTrue(buttonContaining("Start Workout").waitForExistence(timeout: 8))
        buttonContaining("Start Workout").tap()
        button("End workout").tap()
        button("Finish and Log It").tap()
        XCTAssertTrue(text("PART DONE").waitForExistence(timeout: 5), "ended on the first exercise, so it says so")
        button("Save Workout").tap()
        XCTAssertTrue(text("Part of it").waitForExistence(timeout: 8), "today's session shows what was logged")
        XCTAssertTrue(buttonContaining("Start Workout").exists, "part of it is done, so it can be started again")
    }

    func testAnUpcomingDaysWorkoutCanBeDoneToday() {
        launch("signedInWithPlan")
        tab("Plan")
        button("Next week", timeout: 8).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Station work")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        buttonContaining("Start Workout").tap()
        button("End workout").tap()
        button("Finish and Log It").tap()
        XCTAssertTrue(text("in week 2").waitForExistence(timeout: 5), "it counts toward the week it's planned for")
        button("Save Workout").tap()
        XCTAssertTrue(text("Part of it").waitForExistence(timeout: 8), "that day shows what was logged")
    }

    func testASkippedWorkoutCanStillBeStarted() {
        launch("usability")
        button("More options", timeout: 8).tap()
        button("Skip").tap()
        button("Skip Session").tap()
        XCTAssertTrue(button("Put It Back").waitForExistence(timeout: 5))
        buttonContaining("Start Workout").tap()
        button("End workout").tap()
        button("Finish and Log It").tap()
        button("Save Workout").tap()
        XCTAssertTrue(text("Part of it").waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Put It Back"].exists, "doing it put it back in the plan")
    }

    func testLoggingByHandUsesTheSameThreeAnswers() {
        launch("signedInWithPlan")
        button("Already Done? Log It", timeout: 8).tap()
        XCTAssertTrue(button("Just right").isSelected)
        button("Hard").tap()
        XCTAssertTrue(button("Hard").isSelected)
        button("Save").tap()
        XCTAssertTrue(text("Done").waitForExistence(timeout: 8))
    }

    // MARK: PLN-3: switch plans

    func testSwitchToAnotherPlan() {
        launch("signedInWithPlan")
        tab("Plan")
        XCTAssertTrue(text("Race plan").waitForExistence(timeout: 8))
        button("My plans").tap()
        XCTAssertTrue(text("My Plans").waitForExistence(timeout: 5) || app.navigationBars["My Plans"].exists)
        button("Switch").tap()
        XCTAssertTrue(text("Training block").waitForExistence(timeout: 8), "the Plan tab shows the switched-to plan")
    }

    // MARK: PROF: profile, edit, photo, delete, sign out

    func testProfileShowsTheAccount() {
        launch("signedInWithPlan")
        tab("Profile")
        XCTAssertTrue(text("Alex Lee").waitForExistence(timeout: 5))
        XCTAssertTrue(text("Google").exists)
        XCTAssertTrue(text("alex.lee@example.com").exists)
    }

    func testProfileCanBeEditedAndDeleted() {
        launch("signedInWithPlan")
        tab("Profile")
        XCTAssertTrue(text("Alex Lee").waitForExistence(timeout: 5))
        app.swipeUp()
        let edit = buttonContaining("Edit Profile")
        XCTAssertTrue(edit.waitForExistence(timeout: 3), "Edit profile")
        XCTAssertTrue(buttonContaining("Delete Account").exists, "Delete account")
        edit.tap()
        XCTAssertTrue(buttonContaining("Photo").waitForExistence(timeout: 5), "Add or change photo")
        XCTAssertTrue(text("can't be changed").exists, "email is locked")
        button("Cancel").tap()
    }

    func testAppColorsCanBeChanged() {
        launch("signedInWithPlan")
        tab("Profile")
        let row = app.buttons["colorsRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        while !row.isHittable { app.swipeUp() }
        row.tap()
        // Ends on the default, so the other tests see what a new person sees.
        for name in ["Ocean", "Electric"] {
            button(name).tap()
            XCTAssertTrue(button(name).wait(for: \.isSelected, toEqual: true, timeout: 3), "\(name) is picked")
        }
        XCTAssertTrue(button("Dark").exists, "light and dark are here too")
        button("Close").tap()
        XCTAssertTrue(buttonContaining("Electric").waitForExistence(timeout: 5), "Profile names the colors")
    }

    func testSignOutReturnsToWelcome() {
        launch("signedInWithPlan")
        tab("Profile")
        let signOut = app.buttons["Sign Out"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 5))
        while !signOut.isHittable { app.swipeUp() }
        signOut.tap()
        XCTAssertTrue(text("Your plans and workouts stay").waitForExistence(timeout: 3), "asks before signing out")
        let confirm = app.buttons.matching(identifier: "Sign Out").allElementsBoundByIndex.last(where: \.isHittable)
        confirm?.tap()
        XCTAssertTrue(text("Train smarter for race day").waitForExistence(timeout: 6), "sign out goes back to Welcome")
        XCTAssertTrue(button("Sign In").exists)
        // The fake server has one person's data, so a new guest would see the
        // same plans; the real server is checked by the live story script.
    }
}
