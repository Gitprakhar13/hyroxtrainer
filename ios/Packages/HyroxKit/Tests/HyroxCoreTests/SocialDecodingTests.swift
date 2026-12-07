import XCTest
@testable import HyroxCore

/// Real social responses from the Core API (api/test/dump-social-fixtures.ts).
final class SocialDecodingTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testDecodesFeedProfileSearchAndInvites() throws {
        let page = try CoreAPIClient.decoder.decode(FeedPage.self, from: fixture("feed"))
        let item = try XCTUnwrap(page.items.first)
        XCTAssertEqual(item.user.name, "Sam Rivera")
        XCTAssertEqual(item.user.handle, "@sam_rivera")
        XCTAssertTrue(item.user.isPartner)
        XCTAssertEqual(item.reactions.reactions, [ReactionCount(emoji: .fire, count: 1)])
        XCTAssertEqual(item.reactions.myReaction, .fire)
        XCTAssertTrue(item.user.muted)
        XCTAssertEqual(item.title, "Run")
        XCTAssertEqual(item.detail(metric: true), "42 minutes · 8.0 km")
        XCTAssertEqual(item.detail(metric: false), "42 minutes · 5.0 mi")
        XCTAssertNil(page.nextBefore)

        let profile = try CoreAPIClient.decoder.decode(PersonProfile.self, from: fixture("person"))
        XCTAssertEqual(profile.person.username, "sam_rivera")
        XCTAssertTrue(profile.canTrainTogether)
        XCTAssertEqual(profile.followersCount, 1)
        XCTAssertEqual(profile.workouts?.count, 1)
        XCTAssertTrue(profile.visible.workouts)

        struct People: Decodable { var people: [Person] }
        let found = try CoreAPIClient.decoder.decode(People.self, from: fixture("people")).people
        XCTAssertEqual(found.first?.initials, "SR")

        struct Invites: Decodable { var invites: [TrainInvite] }
        let invite = try XCTUnwrap(CoreAPIClient.decoder.decode(Invites.self, from: fixture("invites")).invites.first)
        XCTAssertEqual(invite.role, .partner)
        XCTAssertTrue(invite.needsMyAnswer)
        XCTAssertEqual(invite.with?.name, "Alex Lee")
        XCTAssertEqual(invite.place, "Gym on 5th")

        let me = try CoreAPIClient.decoder.decode(Me.self, from: fixture("me"))
        XCTAssertEqual(me.isPrivate, true)
        XCTAssertEqual(me.privacy?.predictedTime, "friends")
    }

    func testEncodesPrivacyAndInvitesInSnakeCase() throws {
        let patch = ProfilePatch(isPrivate: false, privacy: PrivacySettings(workouts: "nobody"))
        let json = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(patch)) as! [String: Any]
        XCTAssertEqual(json["is_private"] as? Bool, false)
        XCTAssertEqual(json["privacy"] as? [String: String], ["workouts": "nobody"], "only the changed field is sent")
        XCTAssertNil(json["username"])

        let invite = NewTrainInvite(partnerId: UUID(), startsAt: Date(timeIntervalSince1970: 1_800_000_000), place: "Gym")
        let body = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(invite)) as! [String: Any]
        XCTAssertNotNil(body["partner_id"])
        XCTAssertEqual(body["starts_at"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertNil(body["session_id"])
    }

    func testReactionsFromOlderServersAndUnknownEmoji() throws {
        let person = #"{"id": "6f1c1d5e-7c7e-4a4e-9a51-2f0c8f8f1a11"}"#
        let old = #"{"id": "0a1c1d5e-7c7e-4a4e-9a51-2f0c8f8f1a11", "user": \#(person), "completed_at": "2026-12-05T10:00:00.000Z", "kind": "run", "kudos_count": 3, "kudos_by_me": true}"#
        let item = try CoreAPIClient.decoder.decode(FeedItem.self, from: Data(old.utf8))
        XCTAssertEqual(item.reactions, ReactionState(reactions: [.init(emoji: .clap, count: 3)], myReaction: .clap))
        XCTAssertFalse(item.user.muted)

        let future = #"{"reactions": [{"emoji": "unicorn", "count": 2}, {"emoji": "heart", "count": 1}], "my_reaction": "unicorn"}"#
        let state = try CoreAPIClient.decoder.decode(ReactionState.self, from: Data(future.utf8))
        XCTAssertEqual(state.reactions, [ReactionCount(emoji: .heart, count: 1)])
        XCTAssertNil(state.myReaction)
        XCTAssertEqual(state.total, 1)
    }

    func testNamesAndInitials() {
        XCTAssertEqual(Person(id: UUID(), username: "dan_t").name, "@dan_t")
        XCTAssertEqual(Person(id: UUID(), username: "dan_t").initials, "DT")
        XCTAssertEqual(Person(id: UUID()).name, "Athlete")
        XCTAssertEqual(Person(id: UUID(), displayName: "Maya").initials, "M")
    }
}
