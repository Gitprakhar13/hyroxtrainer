import DesignSystem
import XCTest
import WorkoutCore
@testable import AppFeature
@testable import HyroxCore

/// Stands in for the Watch.
@MainActor
final class FakeWatch: WatchTransport {
    var onWorkout: ((WatchWorkout) -> Void)?
    var onReady: (() -> Void)?
    var isReachable = true
    var sent: [WatchSchedule] = []
    func send(_ schedule: WatchSchedule) -> Bool {
        if isReachable { sent.append(schedule) }
        return isReachable
    }
}

@MainActor
final class WatchBridgeTests: XCTestCase {
    private let account = UUID()
    private let watch = FakeWatch()
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "watch-\(UUID().uuidString)")
    }

    private func workout(for id: UUID) -> WatchWorkout {
        WatchWorkout(id: UUID(), accountId: id, request: CreateLogRequest(
            sessionId: nil, kind: "run", status: .completed, durationMinutes: 30, rpe: 6, source: "healthkit"))
    }

    func testScheduleIsSentOnceAndAgainWhenTheWatchIsReady() {
        let bridge = WatchBridge(plans: PlanStore(api: FakeAPI(), cache: .none), transport: watch, defaults: defaults)
        watch.onReady?()
        XCTAssertTrue(watch.sent.isEmpty, "nothing before the sign-in is known, or the Watch would lose its plan")
        watch.isReachable = false
        bridge.accountChanged(to: account)
        watch.isReachable = true
        watch.onReady?()
        XCTAssertEqual(watch.sent.map(\.accountId), [account])
        bridge.sendSchedule()
        XCTAssertEqual(watch.sent.count, 1)
        bridge.accountChanged(to: nil)
        XCTAssertEqual(watch.sent.last, WatchSchedule(accountId: nil, theme: ColorTheme.current.rawValue))
    }

    func testNewColorsAreSentToTheWatch() {
        let before = ColorTheme.current
        defer { ColorTheme.choose(before) }
        ColorTheme.choose(.ocean)
        let bridge = WatchBridge(plans: PlanStore(api: FakeAPI(), cache: .none), transport: watch, defaults: defaults)
        bridge.accountChanged(to: account)
        ColorTheme.choose(.lime)
        bridge.sendSchedule()
        XCTAssertEqual(watch.sent.map(\.theme), ["ocean", "lime"])
    }

    func testAWorkoutThatArrivesBeforeSignInIsLoggedAfter() async {
        let api = FakeAPI()
        let plans = PlanStore(api: api, cache: .none)
        let done = workout(for: account)
        let early = WatchBridge(plans: plans, transport: watch, defaults: defaults)
        early.receive(done)
        early.receive(done)
        await early.logReceived()
        XCTAssertTrue(api.logKeys.isEmpty)

        // The app is opened later: a new bridge finds it.
        let bridge = WatchBridge(plans: plans, transport: watch, defaults: defaults)
        bridge.accountChanged(to: account)
        await bridge.logReceived()
        XCTAssertEqual(api.logKeys, [done.idempotencyKey])
        XCTAssertTrue(bridge.received.isEmpty)
        await bridge.logReceived()
        XCTAssertEqual(api.logKeys.count, 1)
    }

    func testAnotherPersonsWorkoutWaitsForThem() async {
        let api = FakeAPI()
        let bridge = WatchBridge(plans: PlanStore(api: api, cache: .none), transport: watch, defaults: defaults)
        bridge.receive(workout(for: UUID()))
        bridge.receive(workout(for: account))
        bridge.accountChanged(to: account)
        await bridge.logReceived()
        XCTAssertEqual(api.logKeys.count, 1)
        XCTAssertEqual(bridge.received.count, 1)
        bridge.receive(workout(for: account))
        bridge.forgetReceived()
        XCTAssertEqual(bridge.received.count, 1, "only the deleted account's workouts go")
    }

    func testWorkoutsFromTheWatchAppAreLeftToTheBridge() async {
        let api = FakeAPI()
        api.activePlanId = api.draft.id
        let plans = PlanStore(api: api, cache: .none)
        await plans.refresh()
        let health = FakeHealth()
        let day = LocalDay(iso: "2026-11-30")!
        let start = day.date().addingTimeInterval(8 * 3600)
        var own = HealthWorkout(start: start, end: start + 2700, kind: .run, id: "own")
        own.isFromWatchApp = true
        health.workoutsToReturn = [own]
        let model = HealthModel(source: health, cache: .none, defaults: defaults)
        await model.connect()
        await model.logMatchedWorkouts(plans, today: day)
        XCTAssertEqual(health.workoutReads, 1)
        XCTAssertTrue(api.logKeys.isEmpty)
    }
}
