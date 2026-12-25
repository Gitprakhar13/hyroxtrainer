#if DEBUG
import AuthKit
import Foundation
import HyroxCore

/// Launch hooks for the UI tests (HyroxTrainerUITests). Debug builds only.
///
///     -uiTest firstLaunch        guest, nothing seen yet: Splash, Intro, Welcome
///     -uiTest signedIn           signed in with Google, no plan yet
///     -uiTest slowBuild          the same, and a plan takes 40 seconds to build
///     -uiTest signedInWithPlan   signed in, an active plan and a paused one
///     -uiTest usability          the same with a five-exercise workout today
///     -uiTest usabilityInvite    usability plus a friend's invite to answer
///
/// Everything is in memory: no network, no Keychain, nothing saved.
public extension AppModel {
    static func uiTestFromLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> AppModel? {
        guard let i = arguments.firstIndex(of: "-uiTest"), i + 1 < arguments.count else { return nil }
        let scenario = arguments[i + 1]
        let defaults = UserDefaults.standard
        for key in ["hasSeenIntro", "hasSeenWelcome", "healthConnected"] { defaults.removeObject(forKey: key) }

        let person = AuthUser(id: UUID(), isGuest: false, email: "alex.lee@example.com", providers: [.google], name: "Alex Lee")
        let user: AuthUser?
        let plans: Int
        switch scenario {
        case "signedIn", "slowBuild": user = person; plans = 0
        case "signedInWithPlan", "usability", "usabilityInvite": user = person; plans = 2
        default: user = nil; plans = 0
        }
        // Signed in through Welcome sets both (RootView), so mirror that.
        if user != nil { for key in ["hasSeenIntro", "hasSeenWelcome"] { defaults.set(true, forKey: key) } }
        return AppModel(
            config: nil,
            configProblem: nil,
            store: LocalStore(inMemory: true),
            backend: PreviewBackend(user: user),
            api: DemoCoreAPI(plans: plans, fullWorkout: scenario.hasPrefix("usability"), invites: scenario != "usability",
                             buildSeconds: scenario == "slowBuild" ? 40 : 0),
            planCache: .none
        )
    }
}
#endif
