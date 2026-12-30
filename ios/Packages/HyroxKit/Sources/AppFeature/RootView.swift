import AuthKit
import DesignSystem
import SwiftUI

/// Launch flow (screens V4): a short Splash on a cold start (coming back to
/// the app shows the screen the person left, at once), then a three-page
/// Intro on first launch only, then Welcome with Sign Up, Sign In and Explore the App. Sign Up is
/// Apple or Google first, then the plan questions. People who
/// are signed in, or who already explored or built a plan, go straight to
/// the tabs.
public struct RootView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("hasSeenIntro") private var hasSeenIntro = false
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false
    @State private var splashDone = false
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system

    public init() {}

    enum Stage: Equatable { case splash, intro, welcome, home }

    var stage: Stage {
        // Wait for the stored session so a signed-in person never sees Welcome.
        if !splashDone || app.auth.state == .starting { return .splash }
        if case .signedIn = app.auth.state { return .home }
        if hasSeenWelcome { return .home }
        return hasSeenIntro ? .welcome : .intro
    }

    private var clock: ClockStyle {
        switch stage {
        case .splash: .white
        case .welcome: ScreenColor.main.isDeep ? .white : .ink
        case .intro: .system
        case .home: app.tab.clock
        }
    }

    public var body: some View {
        @Bindable var app = app
        ZStack {
            switch stage {
            case .splash:
                SplashView()
                    .transition(.opacity)
            case .intro:
                IntroView { withAnimation(Motion.smooth) { hasSeenIntro = true } }
                    .transition(.opacity)
            case .welcome:
                WelcomeView(
                    onSignUp: { app.startOwnPlan() },
                    onSignIn: { app.accountSheet = .signIn },
                    onExplore: { withAnimation(Motion.smooth) { hasSeenWelcome = true } }
                )
                .transition(.opacity)
            case .home:
                MainTabView()
                    .transition(.opacity)
            }
        }
        .animation(Motion.smooth, value: stage)
        .clockStyle(clock)
        .task {
            try? await Task.sleep(for: .milliseconds(700))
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
                // Swiping down minimizes a build, and only that: the
                // questions and the finished plan close with their buttons.
                .interactiveDismissDisabled(app.plans.generation != .building)
        }
        // The plan is ready: felt wherever the person is in the app, also in
        // the middle of a workout.
        .sensoryFeedback(trigger: app.plans.generation) { old, new in
            guard old == .building else { return nil }
            return switch new {
            case .ready: .success
            case .failed: .error
            default: nil
            }
        }
        .environment(\.screenColor, .main)
        .tint(Palette.accent)
        .onChange(of: appearance, initial: true) { _, choice in choice.apply() }
    }
}

#Preview("First launch") {
    let app = AppModel.preview()
    return RootView().environment(app).environment(app.auth)
}
