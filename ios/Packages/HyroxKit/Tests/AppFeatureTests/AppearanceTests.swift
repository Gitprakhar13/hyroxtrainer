import SwiftUI
import XCTest
@testable import AppFeature

final class AppearanceTests: XCTestCase {
    func testSystemFollowsThePhone() {
        XCTAssertNil(Appearance.system.colorScheme)
        XCTAssertEqual(Appearance.light.colorScheme, .light)
        XCTAssertEqual(Appearance.dark.colorScheme, .dark)
    }

    func testStoredValuesStayStable() {
        // Saved in UserDefaults under "appearance"; renaming a case would reset people's choice.
        XCTAssertEqual(Appearance.allCases.map(\.rawValue), ["system", "light", "dark"])
        XCTAssertEqual(Appearance(rawValue: "dark"), .dark)
    }
}
