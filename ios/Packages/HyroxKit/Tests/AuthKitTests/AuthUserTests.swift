import AuthKit
import XCTest

final class AuthUserTests: XCTestCase {
    func testInitialsComeFromTheNameThenTheEmail() {
        XCTAssertEqual(AuthUser(id: UUID(), isGuest: false, name: "Alex Lee").initials, "AL")
        XCTAssertEqual(AuthUser(id: UUID(), isGuest: false, name: "Prakhar").initials, "P")
        XCTAssertEqual(AuthUser(id: UUID(), isGuest: false, email: "sam@example.com").initials, "SA")
        XCTAssertEqual(AuthUser(id: UUID(), isGuest: true).initials, "G")
    }

    func testFirstName() {
        XCTAssertEqual(AuthUser(id: UUID(), isGuest: false, name: "Alex Lee").firstName, "Alex")
        XCTAssertNil(AuthUser(id: UUID(), isGuest: false).firstName)
    }
}
