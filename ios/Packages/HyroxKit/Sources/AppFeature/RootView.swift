import AuthKit
import DesignSystem
import SwiftUI

/// Launch flow (screens V4): Splash, then a three-page Intro on first launch
/// only, then Welcome with Sign Up, Sign In and Explore the App. Sign Up is
/// Apple or Google first, then the plan questions. People who
/// are signed in, or who already explored or built a plan, go straight to
/// the tabs.
public struct RootView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("hasSeenIntro") private var hasSeenIntro = false
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false
    @State private var splashDone = false

    public init() {}

    enum Stage: Equatable { case splash, intro, welcome, home }

    var stage: Stage {
        // Wait for the stored session so a signed-in person never sees Welcome.
        if !splashDone || app.auth.state == .starting { return .splash }
        if case .signedIn = app.auth.state { return .home }
        if hasSeenWelcome { return .home }
        return hasSeenIntro ? .welcome : .intro
    }

    public var body: some View {
        @Bindable var app = app
        ZStack {
            switch stage {
            case .splash:
                SplashView()
                    .transition(.opacity)
            case .intro:
                IntroView { withAnimation(Motion.slide) { hasSeenIntro = true } }
                    .transition(.opacity)
            case .welcome:
                WelcomeView(
                    onSignUp: { app.startOwnPlan() },
                    onSignIn: { app.accountSheet = .signIn },
                    onExplore: { withAnimation(Motion.slide) { hasSeenWelcome = true } }
                )
                .transition(.opacity)
            case .home:
                MainTabView()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.35), value: stage)
        .task {
            try? await Task.sleep(for: .milliseconds(1500))
            splashDone = true
        }
        .sheet(item: $app.accountSheet, onDismiss: {
            if case .signedIn = app.auth.state { hasSeenWelcome = true }
            app.accountSheetClosed()
        }) { mode in
            SignInSheet(mode: mode, onDone: { app.accountSheet = nil })
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $app.showIntake, onDismiss: {
            // Built a plan from Welcome: go to the tabs.
            if app.plans.activePlan != nil { hasSeenWelcome = true }
        }) {
            IntakeFlow()
                .interactiveDismissDisabled()
        }
        .tint(Palette.accent)
    }
}

#Preview("First launch") {
    let app = AppModel.preview()
    return RootView().environment(app).environment(app.auth)
}
