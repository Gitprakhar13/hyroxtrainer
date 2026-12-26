// swift-tools-version: 6.0
// Shared code for the HyroxTrainer app. Feature modules start as targets in
// this one package and can move to their own packages as they grow
// (architecture doc, "iOS client").
import PackageDescription

let package = Package(
    name: "HyroxKit",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v11)],
    products: [
        .library(name: "AppFeature", targets: ["AppFeature"]),
        .library(name: "AuthKit", targets: ["AuthKit"]),
        .library(name: "HyroxCore", targets: ["HyroxCore"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        // The workout's steps, clock and splits, shared with the Watch app.
        .library(name: "WorkoutCore", targets: ["WorkoutCore"]),
        // Shared with the widget extension: the Live Activity's data and commands.
        .library(name: "WorkoutActivity", targets: ["WorkoutActivity"]),
    ],
    dependencies: [
        .package(url: "https://github.com/supabase/supabase-swift.git", from: "2.55.8"),
        .package(url: "https://github.com/google/GoogleSignIn-iOS.git", from: "9.0.0"),
    ],
    targets: [
        // Colors, type, cards, rings, training-kind icons (screens V2).
        .target(name: "DesignSystem", dependencies: ["HyroxCore"]),
        // Config, models, Core API client, intake, sample plan, local store.
        .target(name: "HyroxCore"),
        // Guest, Apple and Google sign-in on Supabase Auth.
        .target(
            name: "AuthKit",
            dependencies: [
                "HyroxCore",
                .product(name: "Supabase", package: "supabase-swift"),
                .product(name: "GoogleSignIn", package: "GoogleSignIn-iOS", condition: .when(platforms: [.iOS])),
            ]
        ),
        // App shell: welcome, sample plan tabs, sign-in sheet.
        .target(name: "AppFeature", dependencies: ["AuthKit", "HyroxCore", "DesignSystem", "WorkoutActivity", "WorkoutCore"]),
        // Turning a session into steps, the clock and the splits. Only needs
        // HyroxCore, so the Watch app can use it without the sign-in SDKs.
        .target(name: "WorkoutCore", dependencies: ["HyroxCore"]),
        // The lock screen workout (Live Activity): no other dependencies, so
        // the widget extension stays small.
        .target(name: "WorkoutActivity"),
        // Fixtures are real Core API responses (api/test/dump-fixtures.ts).
        .testTarget(name: "HyroxCoreTests", dependencies: ["HyroxCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "DesignSystemTests", dependencies: ["DesignSystem"]),
        .testTarget(name: "AuthKitTests", dependencies: ["AuthKit"]),
        .testTarget(name: "WorkoutCoreTests", dependencies: ["WorkoutCore", "HyroxCore"]),
        .testTarget(name: "AppFeatureTests", dependencies: ["AppFeature", "HyroxCore"]),
    ],
    swiftLanguageModes: [.v5]
)
