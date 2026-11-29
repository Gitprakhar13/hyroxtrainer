import XCTest
@testable import AppFeature
@testable import HyroxCore

final class FakeScheduler: ReminderScheduler, @unchecked Sendable {
    var allowed: Bool?
    var grantOnRequest = true
    private(set) var requests = 0
    private(set) var pending: [ReminderNote] = []

    init(allowed: Bool?) { self.allowed = allowed }

    func isAllowed() async -> Bool? { allowed }
    func request() async -> Bool { requests += 1; allowed = grantOnRequest; return grantOnRequest }
    func replace(with notes: [ReminderNote]) async { pending = notes }
}

@MainActor
final class ReminderModelTests: XCTestCase {
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!

    private func setUp(_ scheduler: FakeScheduler) async -> (ReminderModel, PlanStore) {
        let api = FakeAPI()
        api.activePlanId = api.draft.id
        let plans = PlanStore(api: api, cache: .none)
        await plans.refresh()
        let defaults = UserDefaults(suiteName: "reminders-test-\(UUID())")!
        return (ReminderModel(plans: plans, scheduler: scheduler, defaults: defaults), plans)
    }

    func testSchedulesFromThePlanWhenAllowed() async {
        let scheduler = FakeScheduler(allowed: true)
        let (model, _) = await setUp(scheduler)
        await model.reschedule(now: now, force: true)
        // The plan's Monday run, then Tuesday's check-in for it (the 7 days end before Sunday).
        XCTAssertEqual(scheduler.pending.map(\.kind), [.planForToday, .checkIn])
        XCTAssertEqual(model.scheduled, scheduler.pending)
    }

    func testNeverPromptsOnItsOwn() async {
        let scheduler = FakeScheduler(allowed: nil)
        let (model, _) = await setUp(scheduler)
        await model.reschedule(now: now, force: true)
        XCTAssertEqual(scheduler.requests, 0)
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertTrue(model.shouldOffer)
    }

    func testTurnOnAsksOnceThenSchedules() async {
        let scheduler = FakeScheduler(allowed: nil)
        let (model, _) = await setUp(scheduler)
        await model.reschedule(now: now, force: true)
        await model.enable()
        XCTAssertEqual(scheduler.requests, 1)
        XCTAssertEqual(model.isAllowed, true)
        XCTAssertFalse(model.shouldOffer)
    }

    func testTurningOffRemovesEverything() async {
        let scheduler = FakeScheduler(allowed: true)
        let (model, _) = await setUp(scheduler)
        await model.reschedule(now: now, force: true)
        var off = model.settings
        off.isOn = false
        await model.update(off)
        XCTAssertTrue(scheduler.pending.isEmpty)
    }

    func testDeniedShowsNoOffer() async {
        let scheduler = FakeScheduler(allowed: false)
        let (model, _) = await setUp(scheduler)
        await model.reschedule(now: now, force: true)
        XCTAssertFalse(model.shouldOffer)
        XCTAssertTrue(scheduler.pending.isEmpty)
    }

    func testAnEarlyPickedTimeIsSavedAndUsed() async {
        let scheduler = FakeScheduler(allowed: true)
        let (model, _) = await setUp(scheduler)
        var s = model.settings
        s.hour = 5
        s.minute = 45
        await model.update(s)
        XCTAssertEqual([model.settings.hour, model.settings.minute], [5, 45])
        await model.reschedule(now: now, force: true)
        let fire = scheduler.pending.first.map { Calendar.current.dateComponents([.hour, .minute], from: $0.fireAt) }
        XCTAssertEqual([fire?.hour, fire?.minute], [5, 45])
    }

    func testClearOnSignOut() async {
        let scheduler = FakeScheduler(allowed: true)
        let (model, _) = await setUp(scheduler)
        await model.reschedule(now: now, force: true)
        await model.clear()
        XCTAssertTrue(scheduler.pending.isEmpty)
    }
}
