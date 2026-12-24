import XCTest
@testable import AppFeature
@testable import HyroxCore

@MainActor
final class AIConsentModelTests: XCTestCase {
    private let defaults = UserDefaults(suiteName: "ai-test-\(UUID())")!
    private let me = UUID()

    private func model(_ api: FakeAPI, account: UUID? = nil) -> AIConsentModel {
        let ai = AIConsentModel(api: api, defaults: defaults)
        ai.accountChanged(to: account ?? me)
        return ai
    }

    func testPeopleWithAPlanAreAskedOnce() async {
        let api = FakeAPI()
        let ai = model(api)
        ai.askIfNeeded(hasPlan: true)
        XCTAssertFalse(ai.showQuestion, "the server hasn't said yet")
        await ai.refresh()
        ai.askIfNeeded(hasPlan: false)
        XCTAssertFalse(ai.showQuestion, "asked with the questions instead")
        ai.askIfNeeded(hasPlan: true)
        XCTAssertTrue(ai.showQuestion)
        ai.showQuestion = false
        ai.askIfNeeded(hasPlan: true)
        XCTAssertFalse(ai.showQuestion, "closed without an answer: not again this launch")
        XCTAssertNil(ai.isAllowed)

        await ai.decline()
        let nextLaunch = model(api)
        await nextLaunch.refresh()
        nextLaunch.askIfNeeded(hasPlan: true)
        XCTAssertFalse(nextLaunch.showQuestion, "said no: not asked again")
        XCTAssertEqual(nextLaunch.isAllowed, false)
    }

    func testYesIsRecordedOnTheServerFirst() async {
        let api = FakeAPI()
        let ai = model(api)
        api.offline = true
        let offline = await ai.allow()
        XCTAssertFalse(offline)
        XCTAssertNil(ai.isAllowed)
        XCTAssertNotNil(ai.errorMessage)
        api.offline = false
        let online = await ai.allow()
        XCTAssertTrue(online)
        XCTAssertEqual(ai.isAllowed, true)
        XCTAssertEqual(api.consents, ["grant:ai_processing:\(AITerms.version)"])
    }

    func testTurningOffOfflineIsRetried() async {
        let api = FakeAPI()
        let ai = model(api)
        await ai.allow()
        api.offline = true
        await ai.decline()
        XCTAssertEqual(ai.isAllowed, false)
        XCTAssertTrue(ai.isTurningOff)
        api.offline = false
        let nextLaunch = model(api)
        XCTAssertTrue(nextLaunch.isTurningOff)
        await nextLaunch.refresh()
        XCTAssertFalse(nextLaunch.isTurningOff)
        XCTAssertEqual(nextLaunch.isAllowed, false)
        XCTAssertEqual(api.consents.last, "revoke:ai_processing")
    }

    func testTheAnswerFollowsTheAccount() async {
        let api = FakeAPI()
        api.serverConsents = [Consent(scope: AITerms.scope, policyVersion: AITerms.version)]
        let ai = model(api)
        await ai.refresh()
        XCTAssertEqual(ai.isAllowed, true, "said yes on another phone")
        api.serverConsents = []
        await ai.refresh()
        XCTAssertEqual(ai.isAllowed, false, "turned off on another phone")
        ai.accountChanged(to: UUID())
        XCTAssertNil(ai.isAllowed, "someone else hasn't answered")
    }

    func testNewTermsAreAskedAgain() async {
        let api = FakeAPI()
        api.serverConsents = [Consent(scope: AITerms.scope, policyVersion: "ai-old")]
        let ai = model(api)
        await ai.refresh()
        XCTAssertNil(ai.isAllowed)
        ai.askIfNeeded(hasPlan: true)
        XCTAssertTrue(ai.showQuestion)
    }
}
