import XCTest
@testable import HyroxCore

final class AppConfigTests: XCTestCase {
    func testReadsValues() throws {
        let config = try AppConfig.from(info: [
            "SupabaseURL": "https://abc.supabase.co",
            "SupabaseAnonKey": "key",
            "GIDClientID": "123.apps.googleusercontent.com",
        ])
        XCTAssertEqual(config.supabaseURL.absoluteString, "https://abc.supabase.co")
        XCTAssertEqual(config.supabaseAnonKey, "key")
        XCTAssertEqual(config.googleClientID, "123.apps.googleusercontent.com")
    }

    func testUnsetBuildSettingsCountAsMissing() {
        XCTAssertThrowsError(try AppConfig.from(info: ["SupabaseURL": "$(SUPABASE_URL)", "SupabaseAnonKey": "k"])) {
            XCTAssertEqual($0 as? AppConfig.ConfigError, .missing("SUPABASE_URL"))
        }
        XCTAssertThrowsError(try AppConfig.from(info: ["SupabaseURL": "https://a.supabase.co", "SupabaseAnonKey": " "])) {
            XCTAssertEqual($0 as? AppConfig.ConfigError, .missing("SUPABASE_ANON_KEY"))
        }
    }

    func testRejectsBadURL() {
        XCTAssertThrowsError(try AppConfig.from(info: ["SupabaseURL": "not a url", "SupabaseAnonKey": "k"])) {
            XCTAssertEqual($0 as? AppConfig.ConfigError, .invalid("SUPABASE_URL"))
        }
    }

    func testEmptyGoogleClientIDIsNil() throws {
        let config = try AppConfig.from(info: ["SupabaseURL": "http://127.0.0.1:54321", "SupabaseAnonKey": "k", "GIDClientID": ""])
        XCTAssertNil(config.googleClientID)
    }
}
