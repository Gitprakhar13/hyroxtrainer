import XCTest
@testable import AuthKit

/// Scripted backend: records calls, returns what each test sets up.
final class FakeBackend: AuthBackend, @unchecked Sendable {
    var stored: AuthUser?
    var anonymousResult: Result<AuthUser, AuthFailure> = .success(AuthUser(id: UUID(), isGuest: true))
    var linkResult: Result<AuthUser, AuthFailure>?
    var signInResult: Result<AuthUser, AuthFailure>?
    private(set) var calls: [String] = []

    func restore() async -> AuthUser? { calls.append("restore"); return stored }
    func signInAnonymously() async throws -> AuthUser { calls.append("anonymous"); return try anonymousResult.get() }
    func link(_ credential: IDTokenCredential) async throws -> AuthUser { calls.append("link:\(credential.provider)"); return try linkResult!.get() }
    func signIn(_ credential: IDTokenCredential) async throws -> AuthUser { calls.append("signIn:\(credential.provider)"); return try signInResult!.get() }
    func signOut() async throws { calls.append("signOut") }
}

@MainActor
final class AuthModelTests: XCTestCase {
    let apple = IDTokenCredential(provider: .apple, idToken: "token", rawNonce: "nonce")

    func testFirstLaunchCreatesGuestSilently() async {
        let backend = FakeBackend()
        var saved: [AuthUser?] = []
        let model = AuthModel(backend: backend) { saved.append($0) }
        await model.start()
        XCTAssertEqual(backend.calls, ["restore", "anonymous"])
        guard case .guest = model.state else { return XCTFail("expected guest, got \(model.state)") }
        XCTAssertEqual(saved.count, 1)
    }

    func testRestoresStoredSessionWithoutNewGuest() async {
        let backend = FakeBackend()
        let user = AuthUser(id: UUID(), isGuest: false, email: "a@b.co", providers: [.apple])
        backend.stored = user
        let model = AuthModel(backend: backend)
        await model.start()
        XCTAssertEqual(backend.calls, ["restore"])
        XCTAssertEqual(model.state, .signedIn(user))
    }

    func testOfflineFirstLaunchFallsBackToNoAccount() async {
        let backend = FakeBackend()
        backend.anonymousResult = .failure(.offline)
        let model = AuthModel(backend: backend)
        await model.start()
        XCTAssertEqual(model.state, .noAccount)
    }

    func testGuestLinksAppleKeepingSameUser() async {
        let backend = FakeBackend()
        let guest = AuthUser(id: UUID(), isGuest: true)
        backend.stored = guest
        backend.linkResult = .success(AuthUser(id: guest.id, isGuest: false, email: "x@privaterelay.appleid.com", providers: [.apple]))
        let model = AuthModel(backend: backend)
        await model.start()
        await model.complete(with: apple)
        XCTAssertEqual(backend.calls, ["restore", "link:apple"])
        XCTAssertEqual(model.state.user?.id, guest.id)
        XCTAssertEqual(model.state.user?.isGuest, false)
    }

    func testAlreadyLinkedIdentityAsksBeforeSwitching() async {
        let backend = FakeBackend()
        backend.stored = AuthUser(id: UUID(), isGuest: true)
        backend.linkResult = .failure(.identityAlreadyLinked)
        let existing = AuthUser(id: UUID(), isGuest: false, providers: [.apple])
        backend.signInResult = .success(existing)
        let model = AuthModel(backend: backend)
        await model.start()

        await model.complete(with: apple)
        XCTAssertEqual(model.pendingSwitch, apple)
        guard case .guest = model.state else { return XCTFail("must stay guest until confirmed") }
        XCTAssertNil(model.errorMessage)

        await model.confirmSwitch()
        XCTAssertNil(model.pendingSwitch)
        XCTAssertEqual(model.state, .signedIn(existing))
        XCTAssertEqual(backend.calls.last, "signIn:apple")
    }

    /// The alert closes (and may clear pendingSwitch) before the switch
    /// runs; the switch must still sign in with the credential it showed.
    func testSwitchStillWorksAfterAlertClears() async {
        let backend = FakeBackend()
        backend.stored = AuthUser(id: UUID(), isGuest: true)
        backend.linkResult = .failure(.identityAlreadyLinked)
        let existing = AuthUser(id: UUID(), isGuest: false, providers: [.apple])
        backend.signInResult = .success(existing)
        let model = AuthModel(backend: backend)
        await model.start()
        await model.complete(with: apple)

        let shown = model.pendingSwitch
        model.cancelSwitch()
        await model.confirmSwitch(shown)
        XCTAssertEqual(model.state, .signedIn(existing))
        XCTAssertEqual(backend.calls.last, "signIn:apple")
    }

    /// A returning person on a new phone: the silent guest has nothing, so
    /// Sign In goes straight to their account with no switch prompt.
    func testReturningPersonWithAnEmptyGuestSignsStraightIn() async {
        let backend = FakeBackend()
        backend.stored = AuthUser(id: UUID(), isGuest: true)
        backend.linkResult = .failure(.identityAlreadyLinked)
        let existing = AuthUser(id: UUID(), isGuest: false, providers: [.apple])
        backend.signInResult = .success(existing)
        let model = AuthModel(backend: backend)
        await model.start()

        await model.complete(with: apple, guestHasWork: false)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.state, .signedIn(existing))
        XCTAssertEqual(backend.calls.suffix(2), ["link:apple", "signIn:apple"])
    }

    /// The server is told about the guest while it is still signed in, and
    /// only when it is really left behind.
    func testSwitchingAccountsLeavesTheGuestFirst() async {
        for hasWork in [true, false] {
            let backend = FakeBackend()
            backend.stored = AuthUser(id: UUID(), isGuest: true)
            backend.linkResult = .failure(.identityAlreadyLinked)
            backend.signInResult = .success(AuthUser(id: UUID(), isGuest: false, providers: [.apple]))
            var callsWhenLeft: [[String]] = []
            let model = AuthModel(backend: backend, leaveGuest: { callsWhenLeft.append(backend.calls) })
            await model.start()
            await model.complete(with: apple, guestHasWork: hasWork)
            if hasWork {
                XCTAssertTrue(callsWhenLeft.isEmpty, "not decided yet")
                await model.confirmSwitch()
            }
            XCTAssertEqual(callsWhenLeft, [["restore", "link:apple"]])
            XCTAssertEqual(backend.calls.last, "signIn:apple")
        }
    }

    func testNoAccountSignsInDirectly() async {
        let backend = FakeBackend()
        backend.anonymousResult = .failure(.offline)
        let user = AuthUser(id: UUID(), isGuest: false, providers: [.google])
        backend.signInResult = .success(user)
        let model = AuthModel(backend: backend)
        await model.start()
        await model.complete(with: IDTokenCredential(provider: .google, idToken: "t", rawNonce: "n"))
        XCTAssertEqual(model.state, .signedIn(user))
    }

    func testCancelIsSilentOtherErrorsShow() {
        let model = AuthModel(backend: FakeBackend())
        model.report(.cancelled)
        XCTAssertNil(model.errorMessage)
        model.report(.offline)
        XCTAssertNotNil(model.errorMessage)
    }

    func testSignOutClearsAccount() async {
        let backend = FakeBackend()
        backend.stored = AuthUser(id: UUID(), isGuest: false, providers: [.apple])
        var last: AuthUser?? = .none
        let model = AuthModel(backend: backend) { last = .some($0) }
        await model.start()
        await model.signOut()
        XCTAssertEqual(model.state, .noAccount)
        XCTAssertEqual(last, .some(nil))
    }
}

final class NonceTests: XCTestCase {
    func testHashIsSHA256Hex() {
        XCTAssertEqual(Nonce.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testRandomNonceLengthAndUniqueness() {
        let a = Nonce.random(), b = Nonce.random()
        XCTAssertEqual(a.count, 32)
        XCTAssertNotEqual(a, b)
    }
}
