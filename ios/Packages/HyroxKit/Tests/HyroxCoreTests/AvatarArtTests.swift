import XCTest
@testable import HyroxCore

/// The drawn avatar must look the same on every phone for the same seed.
final class AvatarArtTests: XCTestCase {
    func testSameSeedSameAvatar() {
        let a = AvatarArt(seed: 123_456), b = AvatarArt(seed: 123_456)
        XCTAssertEqual(a.mascot, b.mascot)
        XCTAssertEqual(a.gradient.top, b.gradient.top)
        XCTAssertEqual(a.gradient.bottom, b.gradient.bottom)
        XCTAssertEqual(a.tilt, b.tilt)
        XCTAssertEqual(a.bubbles.map(\.x), b.bubbles.map(\.x))
        XCTAssertTrue((-12...12).contains(a.tilt))
    }

    func testSeedsSpreadAcrossMascotsAndColors() {
        let arts = (0..<200).map(AvatarArt.init(seed:))
        XCTAssertGreaterThan(Set(arts.map(\.mascot.emoji)).count, 18, "neighbouring seeds still differ")
        XCTAssertEqual(Set(arts.map(\.gradient.top)).count, AvatarArt.gradients.count)
    }

    func testShuffleChangesTheMascotAndIdSeedIsStable() {
        for seed in [0, 7, 99, Int(Int32.max)] {
            let next = AvatarArt.shuffled(from: seed)
            XCTAssertNotEqual(AvatarArt(seed: next).mascot, AvatarArt(seed: seed).mascot)
            XCTAssertTrue((0...Int(Int32.max)).contains(next))
        }
        let id = UUID()
        XCTAssertEqual(AvatarArt.seed(for: id), AvatarArt.seed(for: id))
        XCTAssertGreaterThanOrEqual(AvatarArt.seed(for: id), 0)
    }

    func testPersonUsesTheServerSeedElseOneFromTheirId() throws {
        let id = UUID()
        let json = Data(#"{"id":"\#(id.uuidString)","avatar_seed":42}"#.utf8)
        let person = try CoreAPIClient.decoder.decode(Person.self, from: json)
        XCTAssertEqual(person.avatarSeed, 42)
        XCTAssertEqual(person.avatarArt.seed, 42)
        XCTAssertEqual(Person(id: id).avatarArt.seed, AvatarArt.seed(for: id))
    }

    func testShufflePatchSendsTheSeed() throws {
        let body = try CoreAPIClient.encoder.encode(ProfilePatch(avatarSeed: 5))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["avatar_seed"] as? Int, 5)
        XCTAssertEqual(object.count, 1)
    }
}
