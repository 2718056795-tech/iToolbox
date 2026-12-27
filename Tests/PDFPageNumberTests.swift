import Foundation
import XCTest
@testable import ToolboxCore

final class PDFPageNumberTests: XCTestCase {
    func testFormatsAndSkipCoverNumbering() {
        XCTAssertEqual(PDFPageNumber.label(format: .slash, number: 1, total: 3), "1 / 3")
        XCTAssertEqual(PDFPageNumber.label(format: .chineseTotal, number: 1, total: 3), "第 1 页 / 共 3 页")
        XCTAssertEqual(PDFPageNumber.label(format: .chinese, number: 2, total: 3), "第 2 页")
        XCTAssertEqual(PDFPageNumber.label(format: .english, number: 2, total: 3), "Page 2 of 3")
        XCTAssertNil(PDFPageNumber.displayNumber(pageIndex: 0, pageCount: 3, skipCover: true, start: 1))
        XCTAssertEqual(PDFPageNumber.displayNumber(pageIndex: 1, pageCount: 3, skipCover: true, start: 1), 1)
        XCTAssertEqual(PDFPageNumber.displayNumber(pageIndex: 2, pageCount: 3, skipCover: true, start: 4), 5)
        XCTAssertEqual(PDFPageNumber.numberedCount(pageCount: 3, skipCover: true), 2)
        XCTAssertEqual(PDFPageNumber.displayNumber(pageIndex: 0, pageCount: 3, skipCover: false, start: 1), 1)
    }

    func testNonDefaultStartUsesOneDenominator() {
        let last = PDFPageNumber.lastNumber(pageCount: 3, skipCover: false, start: 4)
        XCTAssertEqual((4...6).map { PDFPageNumber.label(format: .slash, number: $0, total: last) },
                       ["4 / 6", "5 / 6", "6 / 6"])
        XCTAssertEqual(PDFPageNumber.lastNumber(pageCount: 3, skipCover: true, start: 4), 5)
    }

    func testMeasuredBoundsRejectOverflowsOnEitherAxis() {
        let label = CGSize(width: 48.2, height: 11.4)
        for corner in PDFPageNumber.Corner.allCases {
            func frame(_ w: CGFloat, _ h: CGFloat) -> CGRect? {
                PDFPageNumber.frame(corner: corner, page: CGSize(width: w, height: h), text: label, fontSize: 10)
            }
            XCTAssertNil(frame(240, 16))
            XCTAssertNil(frame(84, 200))
            XCTAssertNil(frame(85, 47))
            XCTAssertNil(frame(.nan, 100))
            XCTAssertEqual(frame(85, 48), CGRect(x: 18, y: 18, width: 49, height: 12))
        }
    }

    func testSixCornersStayInsideThePage() {
        let page = CGSize(width: 595, height: 842)
        let text = CGSize(width: 48, height: 12)
        for corner in PDFPageNumber.Corner.allCases {
            let origin = PDFPageNumber.origin(corner: corner, page: page, text: text, fontSize: 10)
            XCTAssertGreaterThanOrEqual(origin.x, 0)
            XCTAssertGreaterThanOrEqual(origin.y, 0)
            XCTAssertLessThanOrEqual(origin.x + text.width, page.width)
            XCTAssertLessThanOrEqual(origin.y + text.height, page.height)
            if corner.isTop {
                XCTAssertLessThan(origin.y, page.height / 2)
            } else {
                XCTAssertGreaterThan(origin.y, page.height / 2)
            }
        }
        XCTAssertEqual(PDFPageNumber.fontSize(3), 8)
        XCTAssertEqual(PDFPageNumber.fontSize(40), 18)
        XCTAssertEqual(PDFPageNumber.startNumber(0), 1)
    }
}
