import Foundation
import XCTest
@testable import ToolboxCore

final class WordGlyphBoxTests: XCTestCase {
    func testTallBoxesNeedIndependentFontAndRowEvidenceForColumns() {
        let text = "ID\r\nUSD\n49.81"
        let data = [(0, 10), (10, 10), (240, 12), (252, 13), (265, 13),
                    (300, 10), (310, 10), (320, 5), (325, 10), (335, 10)]
        var boxes = data.enumerated().map { index, pair in
            CGRect(x: CGFloat(pair.0), y: index < 2 ? 120 : 170, width: CGFloat(pair.1), height: 24.7)
        } + [.zero, .zero, .zero]
        XCTAssertEqual(boxes.count, text.utf16.count)
        // Search, contrast and clipping must keep their original decision.
        XCTAssertEqual(WordGlyphBox.indexing(text) { boxes[$0] }, .ambiguous)
        var offsets = [Int]()
        let measured = WordGlyphBox.indexing(text, fontSize: { offsets.append($0); return 18 }) { boxes[$0] }
        XCTAssertEqual(offsets, [6, 8])
        XCTAssertEqual(measured, .compact)
        func result(_ size: CGFloat = 18) -> WordGlyphBox.Indexing {
            WordGlyphBox.indexing(text, fontSize: { _ in size }) { boxes[$0] }
        }
        XCTAssertEqual(result(21), .ambiguous)
        XCTAssertEqual(result(8), .ambiguous)
        XCTAssertEqual(result(.nan), .ambiguous)
        boxes[5].origin.x = 298
        XCTAssertEqual(result(), .ambiguous)
        boxes[5].origin.x = 300
        boxes[7] = .zero
        XCTAssertEqual(result(), .ambiguous)
        boxes[7] = CGRect(x: 320, y: 170, width: 5, height: 24.7)
        for i in 0..<2 { boxes[i].origin.y = 170 }
        XCTAssertEqual(result(), .ambiguous)
    }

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
        XCTAssertEqual(WordGlyphBox.indexing(text) { compact[$0] }, .compact)
        let rotated = compact.map { CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width) }
        XCTAssertEqual(WordGlyphBox.indexing(text, rotated: true) { rotated[$0] }, .compact)
        XCTAssertEqual(WordGlyphBox.indexing(text) { rotated[$0] }, .ambiguous)
        var indexed = boxes
        indexed.insert(.zero, at: 6)
        indexed.insert(.zero, at: 17)
        XCTAssertEqual(WordGlyphBox.indexing(text) { indexed[$0] }, .indexed)
        indexed[indexed.count - 1] = .zero
        indexed[indexed.count - 2] = .zero
        XCTAssertEqual(WordGlyphBox.indexing(text) { indexed[$0] }, .ambiguous)
        XCTAssertEqual(WordGlyphBox.indexing("17.25") { compact[$0] }, .indexed)
        XCTAssertEqual(WordGlyphBox.indexing("") { _ in XCTFail(); return .zero }, .indexed)
    }

    func testCompactBreaksCountUTF16UnitsAndKeepSyntheticSpaces() {
        let text = "列表\r\n😀 13"
        let boxes = [0, 0, 40, 40, 40, 40, 40].map { CGRect(x: 0, y: $0, width: 8, height: 12) }
            + [CGRect.zero, .zero]
        XCTAssertEqual(boxes.count, text.utf16.count)
        XCTAssertEqual(WordGlyphBox.indexing(text) { boxes[$0] }, .compact)
    }

    func testCoveredSingleDigitNeverUsesInkFromFollowingRow() {
        let rows = ["SUMMARY", "9", "12345"]
        let glyphs = rows.enumerated().flatMap { row, text in
            text.indices.enumerated().map { column, _ in
                CGRect(x: 64 + column * 10, y: 63 + row * 50, width: 10, height: 16)
            }
        }
        // In this compact array index 7 is the masked 9. Using string index
        // 8 instead would test the ink of the visible 1 and publish the 9.
        XCTAssertEqual(glyphs[7].minY, 113)
        XCTAssertEqual(glyphs[8].minY, 163)
        for suffix in ["", "\n", "\r\n", "\n\n"] {
            let text = rows.joined(separator: "\n") + suffix
            var boxes = glyphs + Array(repeating: CGRect.zero, count: text.utf16.count - glyphs.count)
            XCTAssertEqual(WordGlyphBox.indexing(text) { boxes[$0] }, .compact)
            boxes[glyphs.count - 1] = .zero
            XCTAssertEqual(WordGlyphBox.indexing(text) { boxes[$0] }, .ambiguous)
            var indexed = glyphs
            indexed.insert(.zero, at: 7)
            indexed.insert(.zero, at: 9)
            indexed += Array(repeating: .zero, count: suffix.utf16.count)
            XCTAssertEqual(WordGlyphBox.indexing(text) { indexed[$0] }, .indexed)
        }
    }

    func testA4LedgerKeepsCellsButCannotVoteAwayOneConflictingRow() {
        let cells = ["SAMPLE", "ID", "AMOUNT", "000123", "-17.25", "000124", "135.60", "ARCHIVE"]
        let text = cells.joined(separator: "\n")
        let origins = [(140, 773), (50, 682), (395, 682), (50, 650),
                       (395, 650), (50, 618), (395, 618), (48, 17)]
        var boxes = [CGRect]()
        for (cell, origin) in zip(cells, origins) {
            for i in 0..<cell.utf16.count {
                boxes.append(CGRect(x: origin.0 + i * 8, y: origin.1, width: 8, height: 14))
            }
        }
        boxes += Array(repeating: .zero, count: cells.count - 1)
        XCTAssertEqual(WordGlyphBox.indexing(text) { boxes[$0] }, .compact)
        let firstAmount = cells.prefix(4).joined().utf16.count
        boxes[firstAmount] = boxes[firstAmount - 1]
        XCTAssertEqual(WordGlyphBox.indexing(text) { boxes[$0] }, .ambiguous)
        boxes[firstAmount] = .zero
        XCTAssertEqual(WordGlyphBox.indexing(text) { boxes[$0] }, .ambiguous)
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
