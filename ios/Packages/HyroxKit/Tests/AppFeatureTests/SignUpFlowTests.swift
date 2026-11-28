import AuthKit
import XCTest
@testable import AppFeature

@MainActor
final class SignUpFlowTests: XCTestCase {
    func testSignUpAsksForAnAccountBeforeTheQuestions() async {
        let app = AppModel.preview()
        await app.auth.start() // creates a guest
        app.startOwnPlan()
        XCTAssertEqual(app.accountSheet, .signUp)
        XCTAssertFalse(app.showIntake)

        await app.auth.complete(with: IDTokenCredential(provider: .google, idToken: "t", rawNonce: "n", fullName: "Alex Lee"))
        app.accountSheet = nil
        app.accountSheetClosed()
        XCTAssertTrue(app.showIntake)
        XCTAssertEqual(app.auth.state.user?.name, "Alex Lee")
    }

    func testClosingSignUpWithoutAnAccountDoesNotOpenTheQuestions() async {
        let app = AppModel.preview()
        await app.auth.start()
        app.startOwnPlan()
        app.accountSheet = nil
        app.accountSheetClosed()
        XCTAssertFalse(app.showIntake)
    }

    func testASignedInPersonGoesStraightToTheQuestions() async {
        let app = AppModel.preview(user: AuthUser(id: UUID(), isGuest: false, providers: [.apple]))
        await app.auth.start()
        app.startOwnPlan()
        XCTAssertTrue(app.showIntake)
        XCTAssertNil(app.accountSheet)
    }
}
