import Foundation
import XCTest
@testable import ToolboxCore

final class PDFRedactionTests: XCTestCase {
    func testPhrasesDropBlanksDuplicatesAndOverflow() {
        let text = "  账号  \n\n账号\n备注\n" + (1...30).map { "项\($0)" }.joined(separator: "\n")
        let phrases = PDFRedaction.phrases(in: text)
        XCTAssertEqual(phrases.first, "账号")
        XCTAssertEqual(phrases.dropFirst().first, "备注")
        XCTAssertEqual(phrases.count, PDFRedaction.phrasesLimit)
        XCTAssertFalse(phrases.contains(""))
    }

    func testPaddingMergeAndCoverageStayInsideThePage() throws {
        let page = CGSize(width: 200, height: 300)
        let bounds = CGRect(origin: .zero, size: page)
        let first = try XCTUnwrap(PDFRedaction.padded(CGRect(x: 10, y: 20, width: 40, height: 12), in: bounds))
        let second = try XCTUnwrap(PDFRedaction.padded(CGRect(x: 48, y: 20, width: 20, height: 12), in: bounds))
        let merged = PDFRedaction.merged([first, second])
        XCTAssertEqual(merged.count, 1)
        XCTAssertTrue(PDFRedaction.covers(CGRect(x: 12, y: 22, width: 10, height: 8), marks: merged))
        XCTAssertFalse(PDFRedaction.covers(CGRect(x: 160, y: 240, width: 10, height: 8), marks: merged))
        let edge = try XCTUnwrap(PDFRedaction.padded(CGRect(x: 0, y: 0, width: 8, height: 8), in: bounds))
        XCTAssertEqual(edge.minX, 0)
        XCTAssertEqual(edge.minY, 0)
        let manual = try XCTUnwrap(PDFRedaction.manualBox(x: 0.1, y: 0.2, width: 0.5, height: 0.1, page: page))
        XCTAssertEqual(manual.minX, 20, accuracy: 0.01)
        XCTAssertEqual(manual.width, 100, accuracy: 0.01)
        XCTAssertNil(PDFRedaction.manualBox(x: 0, y: 0, width: 0.01, height: 0.2, page: page))
    }
}
