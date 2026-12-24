import XCTest
@testable import HyroxCore

/// Decoding real Core API responses, request encoding, and the client's
/// transport (headers, errors) over a stubbed URLSession.
final class CoreAPIModelTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testDecodesPlanTree() throws {
        let plan = try CoreAPIClient.decoder.decode(PlanTree.self, from: fixture("plan"))
        XCTAssertEqual(plan.status, .active)
        XCTAssertEqual(plan.phases.map(\.name), ["Base", "Build", "Peak", "Taper"])
        XCTAssertEqual(plan.weeks.count, 15)
        XCTAssertEqual(plan.goal?.targetSeconds, 5400)
        XCTAssertEqual(plan.goal?.raceDate?.iso, "2027-03-13")
        XCTAssertEqual(plan.targets?.stationSeconds.count, 8)
        XCTAssertNotNil(plan.prediction)
        let first = try XCTUnwrap(plan.weeks.first?.sessions.first)
        XCTAssertEqual(first.kind, .run)
        XCTAssertFalse(first.blocks.isEmpty)
        // Every session's blocks render a non-empty line.
        for session in plan.weeks.flatMap(\.sessions) {
            XCTAssertFalse(session.summary.isEmpty, session.title)
        }
        XCTAssertEqual(plan.week(for: LocalDay(iso: "2026-12-09")!)?.number, 2)
        XCTAssertEqual(plan.week(for: LocalDay(iso: "2026-01-01")!)?.number, 1)
        XCTAssertEqual(plan.phase(ofWeek: 15)?.type, "taper")
    }

    func testDecodesTodayJobPlansAndError() throws {
        let today = try CoreAPIClient.decoder.decode(Today.self, from: fixture("today"))
        XCTAssertEqual(today.plan?.daysToRace, 103)
        XCTAssertEqual(today.week?.phase, "base")
        let session = try XCTUnwrap(today.sessions.first)
        let log = try XCTUnwrap(today.log(for: session))
        XCTAssertEqual(log.status, .completed)
        XCTAssertEqual(log.load, 270)

        let job = try CoreAPIClient.decoder.decode(JobStatus.self, from: fixture("job"))
        XCTAssertTrue(job.succeeded && job.isFinished)
        XCTAssertNotNil(job.result?.planId)

        struct List: Decodable { var plans: [PlanSummary] }
        let list = try CoreAPIClient.decoder.decode(List.self, from: fixture("plans"))
        XCTAssertEqual(list.plans.first?.status, .active)
    }

    func testEncodesRequestsInSnakeCase() throws {
        var answers = IntakeAnswers()
        answers.goal = .target(seconds: 5400)
        answers.fiveK = .from20to25
        answers.raceDate = LocalDay(iso: "2027-03-13")!.date()
        answers.daysPerWeek = 5
        let today = LocalDay(iso: "2026-11-28")!
        let json = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(answers.request(today: today))) as! [String: Any]
        XCTAssertEqual(json["tier"] as? String, "racer")
        XCTAssertEqual(json["start_date"] as? String, "2026-11-28")
        XCTAssertEqual(json["days_per_week"] as? Int, 5)
        let goal = json["goal"] as! [String: Any]
        XCTAssertEqual(goal["target_seconds"] as? Int, 5400)
        XCTAssertEqual(goal["race_date"] as? String, "2027-03-13")
        XCTAssertEqual(goal["weight_class"] as? String, "men")
        XCTAssertEqual((json["benchmarks"] as? [String: Any])?["five_km_s"] as? Int, 1350)

        let log = CreateLogRequest(sessionId: nil, completedAt: Date(timeIntervalSince1970: 0), status: .skipped,
                                   durationMinutes: 40, rpe: 6, notes: "  ")
        let body = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(log)) as! [String: Any]
        XCTAssertEqual(body["completed_at"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertNil(body["duration_minutes"], "skipped logs carry no duration")
        XCTAssertNil(body["notes"], "blank notes are dropped")
        XCTAssertEqual(body["pain_flag"] as? Bool, false)
        XCTAssertNil(body["block_results"], "no splits, no field")

        let timed = CreateLogRequest(sessionId: nil, status: .completed, durationMinutes: 5, rpe: 6, blockResults: [
            BlockResult(exerciseId: "run", position: 0, round: 1, distanceM: 1000, durationS: 300, paceSKm: 300)])
        let sent = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(timed)) as! [String: Any]
        let split = (sent["block_results"] as! [[String: Any]])[0]
        XCTAssertEqual(split["kind"] as? String, "work")
        XCTAssertEqual(split["distance_m"] as? Int, 1000)
        XCTAssertEqual(split["duration_s"] as? Int, 300)
        XCTAssertEqual(split["pace_s_km"] as? Int, 300)
    }

    func testAthleteProfileIsSentOnlyWithHealthInfo() throws {
        var a = IntakeAnswers()
        a.experience = .someRaces
        a.age = 36
        a.heightCm = 180
        a.weightKg = 86
        a.category = .men
        let json = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(a.request(today: LocalDay(iso: "2026-11-28")!))) as! [String: Any]
        let athlete = json["athlete"] as! [String: Any]
        XCTAssertEqual(athlete["experience"] as? String, "some_races")
        XCTAssertEqual(athlete["age"] as? Int, 36)
        XCTAssertEqual(athlete["height_cm"] as? Int, 180)
        XCTAssertEqual(athlete["weight_kg"] as? Int, 86)
        XCTAssertEqual(athlete["sex"] as? String, "men")

        a.useHealthInfo = false
        let off = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(a.request())) as! [String: Any]
        XCTAssertNil(off["athlete"], "no consent, no health data")
    }

    func testInjuriesSplitsAndStationTimesAreSent() throws {
        var a = IntakeAnswers()
        a.injuries = [.knees, .back]
        a.keepEffortModerate = true
        a.lastFinishSeconds = 5400
        a.lastStationSeconds = [270, 180, 240, 300, 330, 120, 280, 400]
        let json = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(a.request(today: LocalDay(iso: "2026-11-28")!))) as! [String: Any]
        let constraints = json["constraints"] as! [String: Any]
        XCTAssertEqual(constraints["avoid_body_areas"] as? [String], ["back", "knees"])
        XCTAssertEqual(constraints["intensity_cap"] as? Int, 7)
        let splits = json["past_splits"] as! [String: Any]
        XCTAssertEqual((splits["stations"] as? [Int])?.count, 8)
        XCTAssertEqual((splits["runs"] as? [Int])?.count, 8)
        XCTAssertEqual(splits["roxzone"] as? Int, 378)

        a.useHealthInfo = false
        XCTAssertNil(a.request().constraints, "no consent, no health data")

        var partial = IntakeAnswers()
        partial.lastStationSeconds[4] = 330
        let bench = try JSONSerialization.jsonObject(with: CoreAPIClient.encoder.encode(partial.request())) as! [String: Any]
        XCTAssertEqual((bench["benchmarks"] as? [String: Any])?["stations_s"] as? [String: Int], ["5": 330])
        XCTAssertNil(bench["past_splits"])
    }

    func testRaceTimeParsing() {
        XCTAssertEqual(RaceTime.parse("4:35"), 275)
        XCTAssertEqual(RaceTime.parse("1:32:10"), 5530)
        XCTAssertNil(RaceTime.parse("4:75"))
        XCTAssertNil(RaceTime.parse("abc"))
        XCTAssertNil(RaceTime.parse("435"))
    }

    func testFinishGoalIsFinisherWithNoTime() {
        let request = IntakeAnswers().request(today: LocalDay(iso: "2026-11-28")!)
        XCTAssertEqual(request.tier, "finisher")
        XCTAssertEqual(request.goal.type, "finish")
        XCTAssertNil(request.goal.targetSeconds)
        XCTAssertNil(request.goal.raceDate)
        XCTAssertNil(request.benchmarks)
        XCTAssertEqual(request.name, "Training block")
    }

    func testRaceDateMustBeTwoWeeksOut() {
        let today = LocalDay(iso: "2026-11-28")!
        var a = IntakeAnswers()
        XCTAssertNil(a.raceDateProblem(today: today))
        a.raceDate = today.adding(days: 3).date()
        XCTAssertNotNil(a.raceDateProblem(today: today))
        a.raceDate = today.adding(days: 30).date()
        XCTAssertNil(a.raceDateProblem(today: today))
    }

    func testLocalDay() {
        XCTAssertNil(LocalDay(iso: "2026-13-01"))
        XCTAssertNil(LocalDay(iso: "26-1-1"))
        let d = LocalDay(iso: "2026-11-30")!
        XCTAssertEqual(d.adding(days: 2).iso, "2026-12-02")
        XCTAssertEqual(d.days(until: LocalDay(iso: "2027-03-13")!), 103)
        XCTAssertEqual(d.weekdayShort(), "Mon")
        XCTAssertLessThan(d, d.adding(days: 1))
    }

    func testBlockDetail() {
        func block(_ f: (inout PlanBlock) -> Void) -> String {
            var b = PlanBlock(id: UUID(), position: 1, label: "x")
            f(&b)
            return b.detail
        }
        XCTAssertEqual(block { $0.sets = 6; $0.distanceM = 1000; $0.targetPaceSKm = 275 }, "6 x 1 km at 4:35 per km")
        XCTAssertEqual(block { $0.sets = 3; $0.distanceM = 50; $0.loadKg = 24 }, "3 x 50 m 24 kg")
        XCTAssertEqual(block { $0.sets = 4; $0.reps = 5; $0.targetRpe = 7 }, "4 x 5 · hard effort (7 of 10)")
        XCTAssertEqual(block { $0.durationS = 1200 }, "20 minutes")
    }
}

extension PlanBlock {
    init(id: UUID, position: Int, label: String) {
        self.init(id: id, position: position, exerciseId: nil, label: label, sets: nil, reps: nil, distanceM: nil,
                  durationS: nil, loadKg: nil, targetPaceSKm: nil, targetRpe: nil, notes: nil)
    }
}

// MARK: - Transport

final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class CoreAPIClientTests: XCTestCase {
    func client(token: String? = "tok") -> CoreAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return CoreAPIClient(baseURL: URL(string: "http://127.0.0.1:8080")!, session: URLSession(configuration: config),
                             token: { token })
    }

    func testSendsBearerIdempotencyKeyAndBody() async throws {
        StubProtocol.handler = { _ in (202, Data(#"{"job_id":"00000000-0000-0000-0000-000000000001","goal_id":"00000000-0000-0000-0000-000000000002"}"#.utf8)) }
        let out = try await client().createPlan(IntakeAnswers().request(), idempotencyKey: "k1")
        XCTAssertEqual(out.jobId.uuidString.lowercased(), "00000000-0000-0000-0000-000000000001")
        let req = try XCTUnwrap(StubProtocol.lastRequest)
        XCTAssertEqual(req.url?.absoluteString, "http://127.0.0.1:8080/v1/plans")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Idempotency-Key"), "k1")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testTodayPassesTheLocalDate() async throws {
        let today = try CoreAPIModelTests().fixture("today")
        StubProtocol.handler = { _ in (200, today) }
        _ = try await client().today(LocalDay(iso: "2026-11-30")!)
        XCTAssertEqual(StubProtocol.lastRequest?.url?.absoluteString, "http://127.0.0.1:8080/v1/today?date=2026-11-30")
    }

    func testMapsErrorBodies() async throws {
        let body = try CoreAPIModelTests().fixture("error")
        StubProtocol.handler = { _ in (404, body) }
        do {
            _ = try await client().plan(UUID())
            XCTFail("expected an error")
        } catch let error as CoreAPIError {
            XCTAssertEqual(error, .server(status: 404, code: "not_found", message: "Plan not found"))
        }
    }

    func testAccountCalls() async throws {
        StubProtocol.handler = { _ in (204, Data()) }
        try await client().deleteAccount()
        XCTAssertEqual(StubProtocol.lastRequest?.httpMethod, "DELETE")
        XCTAssertEqual(StubProtocol.lastRequest?.url?.absoluteString, "http://127.0.0.1:8080/v1/me")

        StubProtocol.handler = { _ in (404, Data(#"{"error":{"code":"not_found","message":"Photo not found"}}"#.utf8)) }
        let none = try await client().photo()
        XCTAssertNil(none, "no photo is not an error")

        StubProtocol.handler = { _ in (200, Data([0xFF, 0xD8])) }
        let photo = try await client().photo()
        XCTAssertEqual(photo, Data([0xFF, 0xD8]))

        StubProtocol.handler = { _ in
            (200, Data(#"{"id":"00000000-0000-0000-0000-000000000001","is_guest":false,"email":"a@example.com","username":"alex_runs","display_name":"Alex","name_source":"custom","photo_updated_at":"2026-11-28T08:00:00.123Z","active_plan_id":null}"#.utf8))
        }
        let me = try await client().updateProfile(ProfilePatch(username: "alex_runs", displayName: "Alex", nameSource: "custom"))
        XCTAssertEqual(me.username, "alex_runs")
        XCTAssertEqual(me.nameSource, "custom")
        XCTAssertNotNil(me.photoUpdatedAt)
        XCTAssertEqual(StubProtocol.lastRequest?.httpMethod, "PATCH")
    }

    func testNoTokenMeansSignedOut() async {
        do {
            _ = try await client(token: nil).me()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? CoreAPIError, .signedOut)
        }
    }
}
