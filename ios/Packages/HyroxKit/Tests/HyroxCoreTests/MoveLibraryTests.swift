import Foundation
import XCTest
@testable import HyroxCore

final class MoveLibraryTests: XCTestCase {
    /// Every exercise the engine can put in a plan has a write-up.
    func testCoversTheEngineCatalog() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../../engine/hyrox_engine/exercises.py").standardized
        let source = try String(contentsOf: root, encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"_e\("([a-z_0-9]+)""#)
        let ids = regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
            Range($0.range(at: 1), in: source).map { String(source[$0]) }
        }
        XCTAssertGreaterThan(ids.count, 30)
        XCTAssertEqual(Set(ids).subtracting(MoveLibrary.entries.keys), [])
    }

    func testEveryEntrySaysWhatToDoWithoutBeingCutOff() {
        for (id, entry) in MoveLibrary.entries {
            XCTAssertLessThanOrEqual(entry.summary.count, MoveLibrary.summaryLimit, id)
            XCTAssertEqual(entry.steps.count, 3, id)
            for step in entry.steps { XCTAssertLessThanOrEqual(step.count, MoveLibrary.stepLimit, "\(id): \(step)") }
            XCTAssertFalse(entry.why.isEmpty, id)
        }
        XCTAssertNil(MoveLibrary.entry(nil))
        XCTAssertEqual(MoveLibrary.entry("row")?.name, "Row")
        XCTAssertEqual(MoveLibrary.entry("dead_bug")?.eachSide, true)
        XCTAssertEqual(MoveLibrary.entry("farmers_carry")?.weightEachHand, true)
    }
}
