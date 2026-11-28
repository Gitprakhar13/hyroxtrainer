import AppFeature
import SwiftData
import SwiftUI

@main
struct HyroxTrainerApp: App {
    @State private var app: AppModel = {
        #if DEBUG
        // UI tests launch with -uiTest <scenario>: in-memory, no network.
        if let model = AppModel.uiTestFromLaunchArguments() { return model }
        #endif
        return AppModel.live()
    }()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.auth)
                .onOpenURL { app.auth.handle(url: $0) }
                .task { await app.start() }
        }
        .modelContainer(app.store.container)
    }
}
