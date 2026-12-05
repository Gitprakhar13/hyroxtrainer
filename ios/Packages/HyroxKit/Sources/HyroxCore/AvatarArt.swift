import Foundation

/// The playful avatar drawn for someone without an account photo: a
/// gradient, two soft bubbles and a sporty mascot, all picked from the
/// person's avatar seed. The seed is stored on the server
/// (profile.profiles.avatar_seed), so every phone draws the same avatar for
/// a person. Pure data here; AppFeature draws it.
public struct AvatarArt: Equatable, Sendable {
    public struct Mascot: Equatable, Sendable {
        public let emoji: String
        /// For the Apple Intelligence prompt ("a cheerful fox athlete").
        public let name: String
    }

    /// Two-stop gradients from the V4 palette (blue, teal, green) plus a
    /// few brighter friends of it. Top-left color first.
    public static let gradients: [(UInt32, UInt32)] = [
        (0x4C9AFF, 0x0A66D8), (0x4FD8C8, 0x0B8478), (0x7EE08F, 0x248A3D),
        (0x8DA2FF, 0x3D5BD9), (0x6FE3F5, 0x1688D8), (0xB7F171, 0x1AAF82),
        (0x9BE7FF, 0x3D5BD9), (0x7CF2D2, 0x0E9FCB), (0xC7B8FF, 0x1E6FE0),
        (0xA6F4C5, 0x0BA8B5),
    ]

    private static let mascotNames: [(String, String)] = [
        ("🦊", "fox"), ("🐼", "panda"), ("🐯", "tiger"), ("🐨", "koala"), ("🦁", "lion"),
        ("🐸", "frog"), ("🐙", "octopus"), ("🦄", "unicorn"), ("🐵", "monkey"), ("🐶", "puppy"),
        ("🐱", "cat"), ("🐰", "bunny"), ("🐻", "bear"), ("🐧", "penguin"), ("🦉", "owl"),
        ("🐢", "turtle"), ("🦖", "dinosaur"), ("🐳", "whale"), ("🦭", "seal"), ("🐝", "bee"),
        ("🦒", "giraffe"), ("🐬", "dolphin"), ("🦦", "otter"), ("🐹", "hamster"),
    ]
    public static let mascots: [Mascot] = mascotNames.map { Mascot(emoji: $0.0, name: $0.1) }

    public let seed: Int
    public let gradient: (top: UInt32, bottom: UInt32)
    public let mascot: Mascot
    /// Mascot tilt in degrees, -12...12.
    public let tilt: Double
    /// Bubble centres as fractions of the avatar's side (0...1).
    public let bubbles: [(x: Double, y: Double, size: Double)]

    public init(seed: Int) {
        self.seed = seed
        // SplitMix64, so nearby seeds still look different.
        var state = UInt64(truncatingIfNeeded: seed) &+ 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
        let g = Self.gradients[Int(next() % UInt64(Self.gradients.count))]
        gradient = (g.0, g.1)
        mascot = Self.mascots[Int(next() % UInt64(Self.mascots.count))]
        tilt = (unit() * 24 - 12).rounded()
        bubbles = [(0.12 + unit() * 0.25, 0.08 + unit() * 0.25, 0.28 + unit() * 0.14),
                   (0.62 + unit() * 0.25, 0.62 + unit() * 0.25, 0.18 + unit() * 0.12)]
    }

    /// A seed for people the server sent none for (older servers): from
    /// their id, so it still never changes.
    public static func seed(for id: UUID) -> Int {
        id.uuidString.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0x7FFF_FFFF }
    }

    /// A fresh seed for "Shuffle" that gives a different mascot or colors.
    public static func shuffled(from current: Int?) -> Int {
        let old = current.map(AvatarArt.init(seed:))
        while true {
            let seed = Int.random(in: 0...Int(Int32.max))
            let art = AvatarArt(seed: seed)
            if art.mascot != old?.mascot { return seed }
        }
    }

    /// What to ask Apple Intelligence for: a cartoon of this mascot.
    public var aiPrompt: String {
        "A cheerful cartoon \(mascot.name) athlete in workout gear, smiling, bright blue and teal background"
    }

    public static func == (a: AvatarArt, b: AvatarArt) -> Bool { a.seed == b.seed }
}
