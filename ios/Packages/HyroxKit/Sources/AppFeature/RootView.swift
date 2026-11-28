import AuthKit
import DesignSystem
import SwiftUI

/// Explore first: Welcome on first launch, then the sample plan in the tab
/// shell. Sign-in is a sheet, offered only when the person wants to make
/// the plan theirs (screens V2).
public struct RootView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false

    public init() {}

    public var body: some View {
        @Bindable var app = app
        Group {
            if hasSeenWelcome {
                MainTabView()
            } else {
                WelcomeView(
                    onExplore: { withAnimation { hasSeenWelcome = true } },
                    onSignIn: { app.showSignIn = true }
                )
            }
        }
        .sheet(isPresented: $app.showSignIn) {
            SignInSheet(onDone: {
                app.showSignIn = false
                hasSeenWelcome = true
            })
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $app.showIntake) {
            IntakeFlow()
                .interactiveDismissDisabled()
        }
        .tint(Palette.orange)
    }
}

#Preview("First launch") {
    let app = AppModel.preview()
    return RootView().environment(app).environment(app.auth)
}
