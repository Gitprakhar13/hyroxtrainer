import XCTest
@testable import AuthKit

/// Sign-in stories with a scripted backend.
@MainActor
final class SignInStoryTests: XCTestCase {
    let google = IDTokenCredential(provider: .google, idToken: "t", rawNonce: "n")

    /// A returning person on a new phone taps Sign In on Welcome. The app
    /// has already made a silent guest, so linking fails (the Google
    /// account has a HyroxTrainer account). The guest has nothing to keep,
    /// so they go straight to their account with no "switch" prompt.
    func testReturningPersonSigningInIsNotAskedToLeaveAGuestPlan() async {
        let backend = FakeBackend()
        backend.linkResult = .failure(.identityAlreadyLinked)
        let existing = AuthUser(id: UUID(), isGuest: false, providers: [.google])
        backend.signInResult = .success(existing)
        let model = AuthModel(backend: backend)
        await model.start() // silent guest
        // Sign In from Welcome: the sheet passes guestHasWork: false.
        await model.complete(with: google, guestHasWork: false)
        XCTAssertEqual(model.state, .signedIn(existing))
        XCTAssertNil(model.pendingSwitch)
    }

    /// Stay signed in: a stored session comes back on the next launch,
    /// without a new guest and without a sign-in screen.
    func testStoredSessionIsRestoredOnRelaunch() async {
        let backend = FakeBackend()
        let user = AuthUser(id: UUID(), isGuest: false, email: "a@b.co", providers: [.apple], name: "Sam Park")
        backend.stored = user
        let model = AuthModel(backend: backend)
        await model.start()
        XCTAssertEqual(model.state, .signedIn(user))
        XCTAssertFalse(backend.calls.contains("anonymous"))
    }

    func testSignOutLeavesNoAccountUntilNextLaunch() async {
        let backend = FakeBackend()
        backend.stored = AuthUser(id: UUID(), isGuest: false, providers: [.apple])
        let model = AuthModel(backend: backend)
        await model.start()
        await model.signOut()
        XCTAssertEqual(model.state, .noAccount)
        XCTAssertNil(model.state.user)
    }
}
