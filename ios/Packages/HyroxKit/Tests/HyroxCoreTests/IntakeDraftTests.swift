import XCTest
@testable import HyroxCore

final class IntakeDraftTests: XCTestCase {
    func testTheUSStartsWithFeetAndPounds() {
        XCTAssertEqual(BodyMeasures.Units.local(Locale(identifier: "en_US")), .us)
        XCTAssertEqual(BodyMeasures.Units.local(Locale(identifier: "de_DE")), .metric)
    }

    func testFeetAndPoundsAreSentAsCentimetresAndKilograms() {
        var draft = IntakeDraft(units: .us)
        XCTAssertNil(draft.toSend.heightCm)
        draft.body.feet = 5
        draft.body.inches = 11
        draft.body.pounds = 180
        XCTAssertEqual(draft.toSend.heightCm, 180)
        XCTAssertEqual(draft.toSend.weightKg, 82)
    }

    func testChangingUnitsCarriesTheNumbersOver() {
        var body = BodyMeasures(units: .metric)
        body.centimetres = 183
        body.kilograms = 80
        body.use(.us)
        XCTAssertEqual([body.feet, body.inches, body.pounds], [6, 0, 176])
        body.use(.metric)
        XCTAssertEqual([body.centimetres, body.kilograms], [183, 80])
    }

    func testEveryAnswerSurvivesSaving() throws {
        var draft = IntakeDraft(now: Date(timeIntervalSinceReferenceDate: 800_000_000), units: .us)
        draft.step = 3
        draft.answers.goal = .target(seconds: 5400)
        draft.answers.fiveK = .from25to30
        draft.answers.injuries = [.knees, .back]
        draft.stationText[2] = "4:35"
        draft.body.feet = 5
        let copy = try JSONDecoder().decode(IntakeDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(copy, draft)
        XCTAssertEqual(copy.toSend.lastStationSeconds[2], 275)
    }
}
