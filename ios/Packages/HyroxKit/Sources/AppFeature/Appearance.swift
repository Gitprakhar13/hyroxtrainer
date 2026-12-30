import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Profile > App Colors > Appearance. System follows the iPhone's Light or Dark setting.
/// The splash stays dark either way.
public enum Appearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    public static let storageKey = "appearance"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil means follow the iPhone.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// Sets the style on every window, so sheets and covers follow too.
    /// UIKit rather than preferredColorScheme, which can stay stuck on a
    /// forced style after going back to System.
    @MainActor
    public func apply() {
        #if canImport(UIKit) && os(iOS)
        let style: UIUserInterfaceStyle = switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] {
                window.overrideUserInterfaceStyle = style
            }
        }
        #endif
    }
}
