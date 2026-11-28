import Foundation

/// Build-time settings, read from Info.plist (filled from the xcconfig files,
/// see docs/setup.md).
public struct AppConfig: Equatable, Sendable {
    public var supabaseURL: URL
    public var supabaseAnonKey: String
    public var googleClientID: String?
    /// The Core API (api/). Optional: without it the app shows the sample plan only.
    public var coreAPIURL: URL?

    public init(supabaseURL: URL, supabaseAnonKey: String, googleClientID: String? = nil, coreAPIURL: URL? = nil) {
        self.supabaseURL = supabaseURL
        self.supabaseAnonKey = supabaseAnonKey
        self.googleClientID = googleClientID
        self.coreAPIURL = coreAPIURL
    }

    public enum ConfigError: Error, Equatable, CustomStringConvertible {
        case missing(String)
        case invalid(String)

        public var description: String {
            switch self {
            case .missing(let key): "\(key) is not set. Add it to ios/Config/Secrets.xcconfig."
            case .invalid(let key): "\(key) is not valid. Check ios/Config/Secrets.xcconfig."
            }
        }
    }

    /// Reads the config from a dictionary shaped like Info.plist.
    public static func from(info: [String: Any]) throws -> AppConfig {
        func value(_ key: String) -> String? {
            guard let raw = info[key] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // An unset build setting arrives empty or as the literal "$(NAME)".
            return trimmed.isEmpty || trimmed.hasPrefix("$(") ? nil : trimmed
        }

        guard let urlString = value("SupabaseURL") else { throw ConfigError.missing("SUPABASE_URL") }
        guard let url = URL(string: urlString), url.scheme == "https" || url.scheme == "http", url.host != nil
        else { throw ConfigError.invalid("SUPABASE_URL") }
        guard let key = value("SupabaseAnonKey") else { throw ConfigError.missing("SUPABASE_ANON_KEY") }

        let api = value("CoreAPIURL").flatMap(URL.init(string:)).flatMap { url in
            (url.scheme == "https" || url.scheme == "http") && url.host != nil ? url : nil
        }
        return AppConfig(supabaseURL: url, supabaseAnonKey: key, googleClientID: value("GIDClientID"), coreAPIURL: api)
    }

    public static func fromMainBundle() throws -> AppConfig {
        try from(info: Bundle.main.infoDictionary ?? [:])
    }
}
