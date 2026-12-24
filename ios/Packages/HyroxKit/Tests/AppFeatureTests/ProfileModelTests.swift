import AuthKit
import XCTest
@testable import AppFeature
@testable import HyroxCore

@MainActor
final class ProfileModelTests: XCTestCase {
    func testEditsNameAndUsernameButNeverSendsEmail() async throws {
        let api = FakeAPI()
        let profile = ProfileModel(api: api)
        await profile.load()
        XCTAssertEqual(profile.me?.email, "a@example.com")

        let saved = await profile.save(name: "  Alex Lee ", username: "alex_runs", choice: .custom)
        XCTAssertTrue(saved)
        XCTAssertEqual(profile.displayName, "Alex Lee")
        XCTAssertEqual(profile.me?.username, "alex_runs")
        XCTAssertEqual(profile.nameChoice, .custom)

        // Show the tag instead: the shown name follows it.
        _ = await profile.save(name: "Alex Lee", username: "alex_runs", choice: .username)
        XCTAssertEqual(profile.displayName, "alex_runs")
        XCTAssertEqual(profile.nameChoice, .username)

        let json = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(
            ProfileModel.patch(name: "A", username: "", choice: .device, deviceName: "Alex's iPhone", current: profile.me))) as! [String: Any]
        XCTAssertNil(json["email"], "email is never sent")
        XCTAssertTrue(json["username"] is NSNull, "an emptied username clears the tag")
        XCTAssertEqual(json["display_name"] as? String, "Alex's iPhone")
        XCTAssertEqual(json["name_source"] as? String, "device")
    }

    func testRefusesBadUsernamesAndShowsTakenOnes() async {
        let api = FakeAPI()
        let profile = ProfileModel(api: api)
        await profile.load()
        XCTAssertFalse(ProfileModel.isValidUsername("no spaces"))
        XCTAssertFalse(ProfileModel.isValidUsername("ab"))
        XCTAssertTrue(ProfileModel.isValidUsername("Alex_99"))

        let bad = await profile.save(name: "Alex", username: "no spaces", choice: .custom)
        XCTAssertFalse(bad)
        XCTAssertNotNil(profile.errorMessage)
        XCTAssertFalse(api.calls.contains("updateProfile"), "checked on the phone first")

        let taken = await profile.save(name: "Alex", username: "taken", choice: .custom)
        XCTAssertFalse(taken)
        XCTAssertEqual(profile.errorMessage, "That username is taken")
        XCTAssertNotNil(ProfileModel.problem(name: "", username: "", choice: .custom))
        XCTAssertNotNil(ProfileModel.problem(name: "Alex", username: "", choice: .username))
    }

    func testPhotoIsSavedLoadedAndRemoved() async {
        let api = FakeAPI()
        let profile = ProfileModel(api: api)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let saved = await profile.setPhoto(jpeg)
        XCTAssertTrue(saved)
        XCTAssertEqual(profile.photo, jpeg)

        let reopened = ProfileModel(api: api)
        await reopened.load()
        XCTAssertEqual(reopened.photo, jpeg, "a new phone gets the same photo")

        let removed = await reopened.removePhoto()
        XCTAssertTrue(removed)
        XCTAssertNil(reopened.photo)
        XCTAssertNil(api.storedPhoto)
    }

    func testShuffleSavesANewAvatarSeedOnTheServer() async {
        let api = FakeAPI()
        api.profile.avatarSeed = 11
        let profile = ProfileModel(api: api)
        await profile.load()
        XCTAssertEqual(profile.avatarArt?.seed, 11)
        let ok = await profile.shuffleAvatar()
        XCTAssertTrue(ok)
        XCTAssertNotEqual(profile.me?.avatarSeed, 11)
        XCTAssertEqual(api.profile.avatarSeed, profile.me?.avatarSeed, "friends get the same seed from the server")
        XCTAssertNotEqual(profile.avatarArt?.mascot, AvatarArt(seed: 11).mascot)
    }

    func testDeleteAccountDeletesOnTheServerThenSignsOut() async {
        let api = FakeAPI()
        let app = AppModel.preview(user: AuthUser(id: UUID(), isGuest: false, email: "a@example.com", providers: [.apple]), api: api)
        await app.start()
        await app.profile.load()
        XCTAssertNotNil(app.profile.me)

        let deleted = await app.deleteAccount()
        XCTAssertTrue(deleted)
        XCTAssertTrue(api.calls.contains("deleteAccount"))
        XCTAssertEqual(app.auth.state, .noAccount)
        XCTAssertNil(app.profile.me)
        XCTAssertNil(app.plans.activePlan)
    }

    func testDeleteDisconnectsAppleFirstAndGoesOnIfThatFails() async {
        for fails in [false, true] {
            let api = FakeAPI()
            api.appleFails = fails
            let app = AppModel.preview(user: AuthUser(id: UUID(), isGuest: false, providers: [.apple]), api: api)
            await app.start()
            let deleted = await app.deleteAccount(appleCode: "code-1")
            XCTAssertTrue(deleted)
            XCTAssertEqual(api.calls.filter { $0 == "revokeApple:code-1" || $0 == "deleteAccount" }, ["revokeApple:code-1", "deleteAccount"])
        }
    }

    func testAGuestCanDeleteTheirData() async {
        let api = FakeAPI()
        let app = AppModel.preview(user: AuthUser(id: UUID(), isGuest: true), api: api)
        await app.start()
        let deleted = await app.deleteAccount()
        XCTAssertTrue(deleted)
        XCTAssertTrue(api.deleted)
        XCTAssertEqual(app.auth.state, .noAccount)
    }

    func testAFailedDeleteKeepsThePersonSignedIn() async {
        let api = FakeAPI()
        let user = AuthUser(id: UUID(), isGuest: false, providers: [.google])
        let app = AppModel.preview(user: user, api: api)
        await app.start()
        api.offline = true
        let deleted = await app.deleteAccount()
        XCTAssertFalse(deleted)
        XCTAssertEqual(app.auth.state, .signedIn(user))
        XCTAssertEqual(app.profile.errorMessage, CoreAPIError.offline.message)
    }
}
