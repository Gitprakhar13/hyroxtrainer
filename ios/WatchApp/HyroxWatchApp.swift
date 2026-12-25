import DesignSystem
import SwiftUI
import WatchKit

@main
struct HyroxWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup { RootView().environment(WatchModel.shared) }
    }
}

final class AppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WatchModel.shared.launch()
    }

    /// watchOS reopened the app because it closed during a workout.
    /// `launch()` picks the workout up again.
    func handleActiveWorkoutRecovery() {
        WatchModel.shared.launch()
    }

    /// Woken for a message from the iPhone. The connection hands it over by
    /// itself, so this only has to leave it a moment to arrive.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            Task { @MainActor in
                if task is WKWatchConnectivityRefreshBackgroundTask { try? await Task.sleep(for: .seconds(3)) }
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

/// Today, or the workout when one is on.
struct RootView: View {
    @Environment(WatchModel.self) private var model

    /// The screen CI asked for (WatchDemo). Always nil in a release.
    private var demo: String? {
        #if DEBUG
        WatchDemo.screen
        #else
        nil
        #endif
    }

    var body: some View {
        content.environment(\.screenColor, .main)
    }

    @ViewBuilder
    private var content: some View {
        if let live = model.live {
            if live.clock.isFinished {
                // The stack fades what scrolls under the clock.
                NavigationStack { FinishView(live: live, startsAtSave: demo == "save") }
            } else {
                LiveView(live: live, page: demo == "controls" ? .controls : .step)
            }
        } else {
            NavigationStack { TodayView() }
        }
    }
}
