import AuthKit
import DesignSystem
import SwiftUI

/// Launch flow (screens V4): Splash on every open (a cold start, and each
/// return from the background), then a three-page Intro on first launch
/// only, then Welcome with Sign Up, Sign In and Explore the App. Sign Up is
/// Apple or Google first, then the plan questions. People who
/// are signed in, or who already explored or built a plan, go straight to
/// the tabs.
public struct RootView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("hasSeenIntro") private var hasSeenIntro = false
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false
    @State private var splashDone = false
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    /// Splash again when the app comes back from the background. It sits on
    /// top of the current screen, so a workout or sheet in progress is kept.
    @State private var returnSplash = false
    @Environment(\.scenePhase) private var scenePhase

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
        .overlay {
            if returnSplash && stage != .splash {
                SplashView().transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.35), value: stage)
        .animation(.easeOut(duration: 0.35), value: returnSplash)
        .task {
            try? await Task.sleep(for: .milliseconds(1500))
            splashDone = true
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                // Also hides the screen in the app switcher.
                returnSplash = true
            case .active where returnSplash:
                Task {
                    try? await Task.sleep(for: .milliseconds(1300))
                    returnSplash = false
                }
            default:
                break
            }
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
        .onChange(of: appearance, initial: true) { _, choice in choice.apply() }
    }
}

#Preview("First launch") {
    let app = AppModel.preview()
    return RootView().environment(app).environment(app.auth)
}
