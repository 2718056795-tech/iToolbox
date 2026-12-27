import Foundation
import XCTest
@testable import ToolboxCore

final class WordGlyphBoxTests: XCTestCase {
    func testSyntheticBreaksMustExplainBothTheTailAndTheBaselines() {
        let rows = ["REPORT", "Item Total", "A001 17.25"]
        let text = rows.joined(separator: "\n")
        var boxes = [CGRect]()
        for (row, line) in rows.enumerated() {
            for i in 0..<line.utf16.count {
                boxes.append(CGRect(x: i * 8, y: row * 30, width: 8, height: 14))
            }
        }
        let compact = boxes + [CGRect.zero, .zero]
        XCTAssertTrue(WordGlyphBox.skipsLineBreaks(text) { compact[$0] })
        let rotated = compact.map { CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width) }
        XCTAssertTrue(WordGlyphBox.skipsLineBreaks(text, rotated: true) { rotated[$0] })
        XCTAssertFalse(WordGlyphBox.skipsLineBreaks(text) { rotated[$0] })
        var indexed = boxes
        indexed.insert(.zero, at: 6)
        indexed.insert(.zero, at: 17)
        XCTAssertFalse(WordGlyphBox.skipsLineBreaks(text) { indexed[$0] })
        indexed[indexed.count - 1] = .zero
        indexed[indexed.count - 2] = .zero
        XCTAssertFalse(WordGlyphBox.skipsLineBreaks(text) { indexed[$0] })
        XCTAssertFalse(WordGlyphBox.skipsLineBreaks("17.25") { compact[$0] })
        XCTAssertFalse(WordGlyphBox.skipsLineBreaks("") { _ in XCTFail(); return .zero })
    }

    func testCompactBreaksCountUTF16UnitsAndKeepSyntheticSpaces() {
        let text = "列表\r\n😀 13"
        let boxes = [0, 0, 40, 40, 40, 40, 40].map { CGRect(x: 0, y: $0, width: 8, height: 12) }
            + [CGRect.zero, .zero]
        XCTAssertEqual(boxes.count, text.utf16.count)
        XCTAssertTrue(WordGlyphBox.skipsLineBreaks(text) { boxes[$0] })
    }

    func testEmptyAndPageSizedBoxesAreRejected() {
        XCTAssertFalse(WordGlyphBox.usable(.zero, fontSize: 14))
        XCTAssertFalse(WordGlyphBox.usable(CGRect(x: 26, y: 160, width: 287, height: 14), fontSize: 14))
        XCTAssertTrue(WordGlyphBox.usable(CGRect(x: 340, y: 200, width: 8, height: 14), fontSize: 14))
    }

    func testMissingTrailingDigitsStayAfterThePreviousGlyph() {
        let dot = CGRect(x: 368, y: 200, width: 4, height: 14)
        let two = WordGlyphBox.following(dot, fontSize: 14)
        let five = WordGlyphBox.following(two, fontSize: 14)
        XCTAssertEqual(two.minX, dot.maxX)
        XCTAssertEqual(five.minX, two.maxX)
        XCTAssertEqual(two.minY, dot.minY)
        XCTAssertTrue(WordGlyphBox.usable(two, fontSize: 14))
        XCTAssertTrue(WordGlyphBox.usable(five, fontSize: 14))
        XCTAssertGreaterThan(five.maxX, two.maxX)
    }

    func testGlyphOnAnotherBaselineIsNotAUsableNeighbor() {
        let totalA = CGRect(x: 368, y: 160, width: 8, height: 14)
        let misplacedL = CGRect(x: 26, y: 200, width: 9, height: 10)
        XCTAssertTrue(WordGlyphBox.usable(misplacedL, fontSize: 14))
        XCTAssertGreaterThan(abs(misplacedL.midY - totalA.midY), 14 * 0.6)
        let recovered = WordGlyphBox.following(totalA, fontSize: 14)
        XCTAssertEqual(recovered.minY, totalA.minY)
        XCTAssertEqual(recovered.minX, totalA.maxX)
        let lastDigit = CGRect(x: 48, y: 200, width: 8, height: 14)
        let amount = CGRect(x: 340, y: 200, width: 8, height: 14)
        XCTAssertGreaterThan(amount.minX - lastDigit.maxX, 14 * 2)
    }
}
