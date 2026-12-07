import XCTest
@testable import HyroxCore

final class PlainWordsTests: XCTestCase {
    func testEffortReadsInWords() {
        XCTAssertEqual(Effort.label(4), "Easy effort (4 of 10)")
        XCTAssertEqual(Effort.label(7), "Hard effort (7 of 10)")
        XCTAssertEqual(Effort.short(2), "effort 2 of 10")
        XCTAssertEqual(Effort.word(10), "All out")
    }

    func testShortFormsFromTheCoachBecomePlainWords() {
        XCTAssertEqual(PlainWords.clean("Jog at RPE 4, walk 90 s after each"), "Jog at effort 4 of 10, walk 90 seconds after each")
        XCTAssertEqual(PlainWords.clean("Tempo @ RPE 6-7"), "Tempo effort 6 to 7 of 10")
        XCTAssertEqual(PlainWords.clean("RPE 3. Easy"), "Effort 3 of 10. Easy")
        XCTAssertEqual(PlainWords.clean("HRV is 12% below your normal."), "heart rate variability is 12% below your normal.")
        XCTAssertEqual(PlainWords.clean("resting HR +7 bpm"), "resting heart rate +7 beats a minute")
        XCTAssertEqual(PlainWords.clean("4 x 400 m @ 5:30/km"), "4 x 400 m at 5:30 per km")
        XCTAssertEqual(PlainWords.clean("Rest 60s between 5 sets"), "Rest 60 seconds between 5 sets")
    }

    func testTextWithoutShortFormsIsUntouched() {
        let text = "Talk-test pace: you can speak in full sentences. 3 sets, rest well."
        XCTAssertEqual(PlainWords.clean(text), text)
    }
}
