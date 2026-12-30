import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Dark or white time and battery over the coloured top of a tab. SwiftUI
/// only offers this with a visible navigation bar, so the window's root is
/// wrapped once in a controller that answers for it.
enum ClockStyle {
    /// Follows light and dark mode.
    case system
    case white
    case ink
}

extension View {
    @ViewBuilder
    func clockStyle(_ style: ClockStyle) -> some View {
        #if os(iOS)
        background(ClockStyleSetter(style: style).frame(width: 0, height: 0).accessibilityHidden(true))
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct ClockStyleSetter: UIViewRepresentable {
    let style: ClockStyle

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.style = style
        view.apply()
    }

    final class Probe: UIView {
        var style: ClockStyle = .system

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // After the window has finished setting up its root.
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        func apply() {
            guard let window, let root = window.rootViewController else { return }
            let host: ClockStyleController
            if let wrapped = root as? ClockStyleController {
                host = wrapped
            } else {
                host = ClockStyleController()
                window.rootViewController = host
                host.wrap(root)
            }
            host.style = switch style {
            case .system: .default
            case .white: .lightContent
            case .ink: .darkContent
            }
        }
    }
}

private final class ClockStyleController: UIViewController {
    var style: UIStatusBarStyle = .default {
        didSet {
            guard style != oldValue else { return }
            UIView.animate(withDuration: 0.2) { self.setNeedsStatusBarAppearanceUpdate() }
        }
    }

    /// Behind a sheet in dark mode the top of the screen is dark, whatever
    /// the tab's colour. iOS asks again when a sheet comes and goes.
    override var preferredStatusBarStyle: UIStatusBarStyle {
        let sheet = children.first?.presentedViewController
        let isCovered = sheet != nil && sheet?.isBeingDismissed == false
        return isCovered && traitCollection.userInterfaceStyle == .dark ? .lightContent : style
    }
    override var childForHomeIndicatorAutoHidden: UIViewController? { children.first }
    override var childForScreenEdgesDeferringSystemGestures: UIViewController? { children.first }

    func wrap(_ root: UIViewController) {
        addChild(root)
        root.view.frame = view.bounds
        root.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(root.view)
        root.didMove(toParent: self)
    }
}
#endif
