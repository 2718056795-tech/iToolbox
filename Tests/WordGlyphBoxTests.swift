import Foundation
import XCTest
@testable import ToolboxCore

final class WordGlyphBoxTests: XCTestCase {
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
