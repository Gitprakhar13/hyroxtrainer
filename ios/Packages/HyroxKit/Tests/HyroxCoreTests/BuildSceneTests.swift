import XCTest
@testable import HyroxCore

final class BuildSceneTests: XCTestCase {
    private let today = LocalDay(iso: "2026-12-25")!

    func testScenesUseThePersonsAnswers() {
        var answers = IntakeAnswers()
        answers.raceDate = today.adding(days: 14 * 7).date()
        answers.goal = .target(seconds: 90 * 60)
        answers.daysPerWeek = 5
        answers.injuries = [.knees, .back]
        let scenes = BuildScene.scenes(for: answers, today: today)
        XCTAssertEqual(scenes.map(\.title), ["14 weeks to race day", "A 1:30:00 finish", "5 days a week",
                                             "Easy on your back and knees", "Every session, step by step",
                                             "Checked before you see it"])
        XCTAssertEqual(scenes[0].art, .weeks(14))
    }

    func testInjuriesNotSharedAreNotMentioned() {
        var answers = IntakeAnswers()
        answers.injuries = [.knees]
        answers.useHealthInfo = false
        XCTAssertFalse(BuildScene.scenes(for: answers, today: today).contains { $0.id == "care" })
    }

    func testWithoutAnswersOnlyWhatIsTrueOfEveryPlan() {
        XCTAssertEqual(BuildScene.scenes(for: nil, today: today).map(\.id), ["steps", "check"])
    }
}
