import XCTest
@testable import AppFeature
@testable import HyroxCore

@MainActor
final class SocialModelTests: XCTestCase {
    func testLoadsFeedRequestsPartnersAndInvites() async {
        let social = SocialModel(api: DemoCoreAPI())
        await social.refresh()
        XCTAssertTrue(social.hasLoaded)
        XCTAssertEqual(social.feed.count, 3)
        XCTAssertEqual(social.requests.map(\.name), ["Maya Okafor"])
        XCTAssertEqual(Set(social.partners.map(\.name)), ["Sam Rivera", "Priya Mehta"])
        XCTAssertEqual(social.upcoming.count, 1)
        XCTAssertTrue(social.upcoming[0].needsMyAnswer)
        XCTAssertEqual(social.weeks.count, 2, "rings for the people you follow")
        XCTAssertEqual(social.forToday(.today).count, 1, "an invite to answer shows on Today")
    }

    func testAFailingFeedShowsRetryAndKeepsTheRest() async {
        let api = FeedOutageAPI()
        let social = SocialModel(api: api)
        await social.refresh()
        XCTAssertTrue(social.hasLoaded, "no endless spinner")
        XCTAssertTrue(social.feedFailed)
        XCTAssertEqual(social.following.count, 1, "following still loads while the feed is down")
        XCTAssertNil(social.errorMessage, "the retry card covers the feed; no bare error line")

        api.feedDown = false
        await social.refresh()
        XCTAssertFalse(social.feedFailed)
        XCTAssertEqual(social.feed.count, 0)
    }

    func testSearchesFollowsAndUnfollows() async throws {
        let social = SocialModel(api: DemoCoreAPI())
        await social.refresh()
        XCTAssertNil(SocialModel.searchable("@d"), "2 letters at least, @ not counted")
        XCTAssertEqual(SocialModel.searchable(" dan "), "dan")
        await social.search("@dan")
        let dan = try XCTUnwrap(social.results.first)
        XCTAssertEqual(dan.following, .none)

        // Dan is private: following him sends a request.
        let asked = await social.follow(dan)
        XCTAssertEqual(asked?.following, .pending)
        XCTAssertEqual(social.results.first?.following, .pending)
        XCTAssertFalse(social.following.contains { $0.id == dan.id })

        await social.unfollow(try XCTUnwrap(social.results.first))
        XCTAssertEqual(social.results.first?.following, FollowState.none)
    }

    func testAnswersRequestsAndBlocks() async throws {
        let social = SocialModel(api: DemoCoreAPI())
        await social.refresh()
        let maya = try XCTUnwrap(social.requests.first)
        await social.answer(request: maya, accept: true)
        XCTAssertTrue(social.requests.isEmpty)

        let sam = try XCTUnwrap(social.partners.first { $0.name == "Sam Rivera" })
        let blocked = await social.block(sam)
        XCTAssertTrue(blocked)
        XCTAssertFalse(social.feed.contains { $0.user.id == sam.id })
        XCTAssertFalse(social.partners.contains { $0.id == sam.id })
        XCTAssertNil(social.weeks[sam.id])
    }

    func testReactionsShowAtOnceSwapAndGoBackWhenTheCallFails() async throws {
        let social = SocialModel(api: DemoCoreAPI())
        await social.refresh()
        // Sam's sled session: 🔥 2, 💪 1.
        let item = try XCTUnwrap(social.feed.first)
        await social.react(item, .fire)
        XCTAssertEqual(social.feed.first?.reactions.myReaction, .fire)
        XCTAssertEqual(social.feed.first?.reactions.reactions, [.init(emoji: .fire, count: 3), .init(emoji: .muscle, count: 1)])
        await social.react(try XCTUnwrap(social.feed.first), .muscle)
        XCTAssertEqual(social.feed.first?.reactions.reactions, [.init(emoji: .fire, count: 2), .init(emoji: .muscle, count: 2)])
        await social.react(try XCTUnwrap(social.feed.first), nil)
        XCTAssertEqual(social.feed.first?.reactions, item.reactions)

        let failing = SocialModel(api: FailingKudosAPI(item: item))
        await failing.refresh()
        await failing.react(item, .party)
        XCTAssertEqual(failing.feed.first?.reactions, item.reactions)
        XCTAssertNotNil(failing.errorMessage)
    }

    func testMutesWorkoutAlertsPerPerson() async throws {
        let social = SocialModel(api: DemoCoreAPI())
        await social.refresh()
        let sam = try XCTUnwrap(social.following.first { $0.name == "Sam Rivera" })
        XCTAssertFalse(sam.muted)
        await social.setMuted(sam, true)
        XCTAssertEqual(social.following.first { $0.id == sam.id }?.muted, true)
        XCTAssertEqual(social.partners.first { $0.id == sam.id }?.muted, true)
        XCTAssertTrue(social.feed.contains { $0.user.id == sam.id }, "muting keeps their workouts in the feed")
        await social.setMuted(try XCTUnwrap(social.following.first { $0.id == sam.id }), false)
        XCTAssertEqual(social.following.first { $0.id == sam.id }?.muted, false)
    }

    func testSendsAndAnswersTrainInvites() async throws {
        let social = SocialModel(api: DemoCoreAPI())
        await social.refresh()
        let priya = try XCTUnwrap(social.partners.first { $0.name == "Priya Mehta" })
        let when = Date().addingTimeInterval(86_400)
        let sent = await social.send(NewTrainInvite(partnerId: priya.id, startsAt: when, title: "Train together"))
        XCTAssertTrue(sent)
        XCTAssertEqual(social.upcoming.count, 2)

        let toAnswer = try XCTUnwrap(social.upcoming.first { $0.needsMyAnswer })
        await social.answer(toAnswer, .accept)
        let on = try XCTUnwrap(social.invites.first { $0.id == toAnswer.id })
        XCTAssertEqual(on.status, .accepted)
        XCTAssertEqual(social.joint(on: LocalDay(on.startsAt)).map(\.id), [on.id])
    }

    func testOnlyUpcomingTrainingSessionsCanBeShared() async {
        let social = SocialModel(api: DemoCoreAPI())
        let today = LocalDay.today
        func session(_ day: LocalDay, kind: TrainingKind = .run) -> PlannedSession {
            PlannedSession(id: UUID(), scheduledOn: day, type: "easy_run", kind: kind, title: "Easy run", targetMinutes: 30,
                           targetRpe: 4, isKey: false, source: "generated", status: .planned, rationale: nil, blocks: [])
        }
        XCTAssertFalse(social.canInvite(to: session(today)), "no partners yet")
        await social.refresh()
        XCTAssertTrue(social.canInvite(to: session(today)))
        XCTAssertFalse(social.canInvite(to: session(today.adding(days: -1))))
        XCTAssertFalse(social.canInvite(to: session(today, kind: .rest)))
    }

    func testDefaultInviteTimeIsSixPMAndNeverPast() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let morning = cal.date(from: DateComponents(year: 2027, month: 1, day: 10, hour: 9))!
        let day = LocalDay(morning, calendar: cal)
        let start = TrainInviteSheet.defaultStart(for: day, now: morning, calendar: cal)
        XCTAssertEqual(cal.component(.hour, from: start), 18)
        let late = cal.date(from: DateComponents(year: 2027, month: 1, day: 10, hour: 20))!
        XCTAssertGreaterThan(TrainInviteSheet.defaultStart(for: day, now: late, calendar: cal), late)
    }

    func testPrivacyDefaultsAndSaving() async {
        let profile = ProfileModel(api: DemoCoreAPI())
        await profile.load()
        XCTAssertFalse(profile.isPrivate, "profiles are public by default")
        XCTAssertTrue(profile.shares(\.workouts))
        let saved = await profile.savePrivacy(privacy: PrivacySettings(workouts: "nobody"))
        XCTAssertTrue(saved)
        XCTAssertFalse(profile.shares(\.workouts))
        XCTAssertTrue(profile.shares(\.goal), "other fields stay")
        _ = await profile.savePrivacy(isPrivate: true)
        XCTAssertTrue(profile.isPrivate)
    }

    func testAppleHealthWorkoutsAreNotSharedUntilTurnedOn() async {
        let profile = ProfileModel(api: DemoCoreAPI())
        await profile.load()
        XCTAssertFalse(profile.sharesImports)
        _ = await profile.savePrivacy(privacy: PrivacySettings(imports: "friends"))
        XCTAssertTrue(profile.sharesImports)
        XCTAssertTrue(profile.shares(\.workouts), "other fields stay")
    }

    func testOnlyMembersWhoHaventChosenAreAskedAboutVisibility() async {
        let api = FakeAPI()
        let profile = ProfileModel(api: api)
        await profile.load()
        XCTAssertFalse(profile.needsVisibilityChoice, "an older server doesn't say")
        api.profile.visibilityChosen = false
        await profile.load()
        XCTAssertTrue(profile.needsVisibilityChoice)
        api.profile.isGuest = true
        await profile.load()
        XCTAssertFalse(profile.needsVisibilityChoice, "guests have no followers")
    }
}

/// Serves one feed item and fails every reaction call.
private final class FailingKudosAPI: CoreAPI, @unchecked Sendable {
    let item: FeedItem
    init(item: FeedItem) { self.item = item }

    func feed(before: Date?) async throws -> FeedPage { FeedPage(items: [item]) }
    func react(_ logID: UUID, with reaction: Reaction?) async throws -> ReactionState { throw CoreAPIError.offline }

    func me() async throws -> Me { Me(id: UUID(), isGuest: false) }
    func createPlan(_ request: CreatePlanRequest, idempotencyKey: String) async throws -> CreatePlanResponse { throw CoreAPIError.offline }
    func job(_ id: UUID) async throws -> JobStatus { throw CoreAPIError.offline }
    func plans() async throws -> [PlanSummary] { [] }
    func plan(_ id: UUID) async throws -> PlanTree { throw CoreAPIError.offline }
    func accept(plan id: UUID) async throws -> PlanTree { throw CoreAPIError.offline }
    func activate(plan id: UUID) async throws -> PlanTree { throw CoreAPIError.offline }
    func archive(plan id: UUID) async throws -> PlanTree { throw CoreAPIError.offline }
    func update(session id: UUID, _ patch: SessionPatch) async throws -> PlannedSession { throw CoreAPIError.offline }
    func today(_ day: LocalDay) async throws -> Today { throw CoreAPIError.offline }
    func log(_ request: CreateLogRequest, idempotencyKey: String) async throws -> WorkoutLog { throw CoreAPIError.offline }
    func logs(from: LocalDay, to: LocalDay) async throws -> [WorkoutLog] { [] }
}

/// The feed fails (as it did against a server older than the database)
/// while everything else answers.
private final class FeedOutageAPI: CoreAPI, @unchecked Sendable {
    var feedDown = true

    func feed(before: Date?) async throws -> FeedPage {
        if feedDown { throw CoreAPIError.server(status: 500, code: "internal", message: "Something went wrong") }
        return FeedPage(items: [])
    }
    func following() async throws -> [Person] { [Person(id: UUID(), username: "sam", displayName: "Sam Rivera")] }

    func me() async throws -> Me { Me(id: UUID(), isGuest: false) }
    func createPlan(_ request: CreatePlanRequest, idempotencyKey: String) async throws -> CreatePlanResponse { throw CoreAPIError.offline }
    func job(_ id: UUID) async throws -> JobStatus { throw CoreAPIError.offline }
    func plans() async throws -> [PlanSummary] { [] }
    func plan(_ id: UUID) async throws -> PlanTree { throw CoreAPIError.offline }
    func accept(plan id: UUID) async throws -> PlanTree { throw CoreAPIError.offline }
    func activate(plan id: UUID) async throws -> PlanTree { throw CoreAPIError.offline }
    func archive(plan id: UUID) async throws -> PlanTree { throw CoreAPIError.offline }
    func update(session id: UUID, _ patch: SessionPatch) async throws -> PlannedSession { throw CoreAPIError.offline }
    func today(_ day: LocalDay) async throws -> Today { throw CoreAPIError.offline }
    func log(_ request: CreateLogRequest, idempotencyKey: String) async throws -> WorkoutLog { throw CoreAPIError.offline }
    func logs(from: LocalDay, to: LocalDay) async throws -> [WorkoutLog] { [] }
}
