import Foundation
import XCTest
@testable import ToolboxCore

final class PDFStampTests: XCTestCase {
    func testPresetsScopeAndDateLine() {
        XCTAssertEqual(PDFStamp.Preset.allCases.map(\.rawValue), ["已审核", "机密", "原件一致", "仅限复印", "作废", "草稿"])
        XCTAssertEqual(PDFStamp.cleaned("  "), "已审核")
        XCTAssertEqual(PDFStamp.cleaned("内部传阅"), "内部传阅")
        XCTAssertTrue(PDFStamp.applies(pageIndex: 0, pageCount: 3, scope: .first))
        XCTAssertFalse(PDFStamp.applies(pageIndex: 1, pageCount: 3, scope: .first))
        XCTAssertTrue(PDFStamp.applies(pageIndex: 2, pageCount: 3, scope: .last))
        XCTAssertFalse(PDFStamp.applies(pageIndex: 0, pageCount: 3, scope: .last))
        XCTAssertEqual(PDFStamp.dateLine(includeDate: true, date: "2026-12-27"), "2026-12-27")
        XCTAssertNil(PDFStamp.dateLine(includeDate: false, date: "2026-12-27"))
        XCTAssertEqual(PDFStamp.angle(12), 15)
        XCTAssertEqual(PDFStamp.angle(-2), 0)
    }

    func testLongRotatedStampCornersStayOnPaper() {
        for page in [CGSize(width: 595, height: 842), CGSize(width: 180, height: 100)] {
            for corner in PDFStamp.Corner.allCases {
                for angle in [-15.0, 0.0, 15.0] {
                    let box = PDFStamp.frame(page: page, corner: corner, title: String(repeating: "章", count: 16),
                                             dated: true, angle: angle)
                    let r = abs(angle) * .pi / 180
                    let dx = (box.width * cos(r) + box.height * sin(r)) / 2
                    let dy = (box.width * sin(r) + box.height * cos(r)) / 2
                    XCTAssertGreaterThan(box.midX - dx, 0)
                    XCTAssertGreaterThan(box.midY - dy, 0)
                    XCTAssertLessThan(box.midX + dx, page.width)
                    XCTAssertLessThan(box.midY + dy, page.height)
                }
            }
        }
    }

    func testStampFramesStayInsideThePage() {
        let page = CGSize(width: 595, height: 842)
        for corner in PDFStamp.Corner.allCases {
            let box = PDFStamp.frame(page: page, corner: corner, title: "原件一致", dated: true)
            XCTAssertGreaterThanOrEqual(box.minX, 0)
            XCTAssertGreaterThanOrEqual(box.minY, 0)
            XCTAssertLessThanOrEqual(box.maxX, page.width)
            XCTAssertLessThanOrEqual(box.maxY, page.height)
        }
        let center = PDFStamp.frame(page: page, corner: .center, title: "机密", dated: false)
        XCTAssertEqual(center.midX, page.width / 2, accuracy: 1)
        XCTAssertEqual(center.midY, page.height / 2, accuracy: 1)
    }
}
