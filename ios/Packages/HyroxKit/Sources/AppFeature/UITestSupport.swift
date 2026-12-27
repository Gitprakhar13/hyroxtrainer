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
///     -uiTest recoveryGood       usability with Apple Health: a good night
///     -uiTest recoveryLow        the same after a short night, and a new plan
///                                takes 40 seconds to build
///
/// Everything is in memory: no network, no Keychain, nothing saved.
public extension AppModel {
    static func uiTestFromLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> AppModel? {
        guard let i = arguments.firstIndex(of: "-uiTest"), i + 1 < arguments.count else { return nil }
        let scenario = arguments[i + 1]
        let defaults = UserDefaults.standard
        for key in ["hasSeenIntro", "hasSeenWelcome", "healthConnected", "recoveryFeel", "recoveryEaseDecided", "sleepGoalMinutes"] { defaults.removeObject(forKey: key) }

        let person = AuthUser(id: UUID(), isGuest: false, email: "alex.lee@example.com", providers: [.google], name: "Alex Lee")
        let user: AuthUser?
        let plans: Int
        switch scenario {
        case "signedIn", "slowBuild": user = person; plans = 0
        case "signedInWithPlan", "usability", "usabilityInvite", "recoveryGood", "recoveryLow": user = person; plans = 2
        default: user = nil; plans = 0
        }
        // Signed in through Welcome sets both (RootView), so mirror that.
        if user != nil { for key in ["hasSeenIntro", "hasSeenWelcome"] { defaults.set(true, forKey: key) } }
        let recovery = scenario.hasPrefix("recovery")
        if recovery { defaults.set(true, forKey: "healthConnected") }
        return AppModel(
            config: nil,
            configProblem: nil,
            store: LocalStore(inMemory: true),
            backend: PreviewBackend(user: user),
            api: DemoCoreAPI(plans: plans, fullWorkout: scenario.hasPrefix("usability") || recovery,
                             invites: scenario != "usability" && !recovery, history: recovery,
                             buildSeconds: ["slowBuild", "recoveryLow"].contains(scenario) ? 40 : 0),
            planCache: .none,
            // Not connected yet in "usability", so Today offers it.
            health: recovery || scenario == "usability"
                ? HealthModel(source: DemoHealth(goodNight: scenario != "recoveryLow"), cache: .none) : nil
        )
    }
}

/// Two months of steady mornings from a Watch, then last night.
private struct DemoHealth: HealthSource {
    let goodNight: Bool
    var isAvailable: Bool { true }
    func requestAccess() async throws {}
    func workouts(from: Date, to: Date) async throws -> [HealthWorkout] { [] }

    func snapshot(weeks: Int) async throws -> FitnessSnapshot {
        var s = FitnessSnapshot()
        let monday = FitnessMath.weekly([(.now, 0)])[0].date
        func weekly(_ values: [Double]) -> [FitnessSnapshot.Point] {
            values.enumerated().map { .init(date: monday.addingTimeInterval(Double($0.offset - values.count + 1) * 7 * 86_400), value: $0.element) }
        }
        s.restingHeartRate = weekly([56, 56, 55, 56, 55, 54, 54, 53, 53, 52, 52, 52])
        s.paceAtReferenceHR = weekly([402, 398, 400, 396, 395, 392, 390, 388, 385, 381, 378, 376])
        s.runZones = (0..<8).map { .init(weekStart: monday.addingTimeInterval(Double($0 - 7) * 7 * 86_400), minutes: [12, 28, 6, 4, 0]) }
        s.maxHeartRate = 188
        return s
    }

    func dailyMetrics(days: Int) async throws -> [DailyMetrics] {
        let today = LocalDay.today
        let asleep = [450, 430, 445, 400, 415, 470, 400, 440, 420, 405, 455, 395, 475, 420]
        let bed = [670, 660, 720, 690, 735, 710, 665, 675, 700, 655, 710, 745, 685, 660]
        return (0..<days).reversed().map { back in
            let last = back == 0 && !goodNight
            let minutes = last ? 320 : back == 0 ? 460 : asleep[back % 14]
            var day = DailyMetrics(date: today.adding(days: -back), restingHr: last ? 60 : [52, 53, 51, 54, 52, 50, 55][back % 7],
                                   hrvMs: last ? 41 : [58, 63, 52, 60, 55, 66, 51, 59][back % 8], sleepMinutes: minutes)
            let start = day.date.date().addingTimeInterval(Double((last ? 770 : bed[back % 14]) - 720) * 60)
            day.sleepStart = start
            day.sleepEnd = start.addingTimeInterval(Double(minutes + 15) * 60)
            return day
        }
    }
}
#endif
