import Foundation

/// How hard a step should feel, in plain words. The plan stores effort on a
/// 1 to 10 scale; people never see a short form for it (Prakhar, 2026-12-07:
/// "don't use short form words like RPE").
public enum Effort {
    /// "Very easy", "Easy", "Moderate", "Hard", "All out".
    public static func word(_ level: Int) -> String {
        switch level {
        case ...2: "Very easy"
        case 3...4: "Easy"
        case 5...6: "Moderate"
        case 7...8: "Hard"
        default: "All out"
        }
    }

    /// "Easy effort (4 of 10)".
    public static func label(_ level: Int) -> String {
        "\(word(level)) effort (\(level) of 10)"
    }

    /// How hard a heart rate is for someone, in the same words.
    public static func word(heartRate: Double, max: Int) -> String {
        switch heartRate / Double(Swift.max(max, 1)) {
        case ..<0.6: word(2)
        case ..<0.7: word(4)
        case ..<0.8: word(6)
        case ..<0.92: word(8)
        default: word(10)
        }
    }

    /// "effort 4 of 10", for running text.
    public static func short(_ level: Int) -> String {
        "effort \(level) of 10"
    }
}

/// "1 minute", "45 minutes".
public func counted(_ n: Int, _ noun: String) -> String {
    "\(n) \(noun)\(n == 1 ? "" : "s")"
}

/// Rewrites short forms in text the server or the coach wrote ("RPE 4",
/// "resting HR", "HRV", "90 s", "5:30/km") into plain words for display.
/// Only for showing text: the workout timer still reads the raw notes.
public enum PlainWords {
    private static let patterns: [(String, String)] = [
        // "RPE 4-5", "RPE 4", "@ RPE 6", "(RPE 7)"
        (#"(?:@\s*)?\bRPE\s*(\d+)\s*[-–]\s*(\d+)"#, "effort $1 to $2 of 10"),
        (#"(?:@\s*)?\bRPE\s*(\d+)"#, "effort $1 of 10"),
        (#"\bRPE\b"#, "effort"),
        (#"\bHRV\b"#, "heart rate variability"),
        (#"\bRHR\b"#, "resting heart rate"),
        (#"\bHR\b"#, "heart rate"),
        (#"(\d)\s*bpm\b"#, "$1 beats a minute"),
        (#"\bbpm\b"#, "beats a minute"),
        (#"\bVO2\s?max\b"#, "cardio fitness (VO₂ max)"),
        (#"\bEMOM\b"#, "every minute on the minute"),
        (#"\bAMRAP\b"#, "as many rounds as you can"),
        (#"\bWU\b"#, "warm-up"),
        (#"\bCD\b"#, "cool-down"),
        (#"\s@\s"#, " at "),
        // "5:30/km", "5:30 /km", "6:00/km pace"
        (#"(\d)\s*/\s*km\b"#, "$1 per km"),
        // "90 s", "90s", "30-45 s" (not "5 sets" or "10 s/km", which is gone above)
        (#"(\d)\s?s\b(?![-'’])"#, "$1 seconds"),
        (#"(\d)\s?secs?\b"#, "$1 seconds"),
        (#"(\d)\s?mins?\b"#, "$1 minutes"),
        // Singular after 1 ("1 minutes" from the rules above).
        (#"(?<![\d.])1 (second|minute)s\b"#, "1 $1"),
    ]

    // Compiled once; NSRegularExpression is immutable and safe to share.
    nonisolated(unsafe) private static let rules: [(NSRegularExpression, String)] = patterns.map { pattern, template in
        (try! NSRegularExpression(pattern: pattern), template)
    }

    public static func clean(_ text: String) -> String {
        var out = text
        for (regex, template) in rules {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: template)
        }
        // "effort" at the start of a sentence reads better capitalised.
        if out.hasPrefix("effort") { out = "E" + out.dropFirst() }
        return out
    }

    public static func clean(_ text: String?) -> String? {
        text.map { clean($0) }
    }
}
