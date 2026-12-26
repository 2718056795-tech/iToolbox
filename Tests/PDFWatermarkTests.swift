import Foundation
import XCTest
@testable import ToolboxCore

final class PDFWatermarkTests: XCTestCase {
    private let page = CGSize(width: 595, height: 842)

    func testAutomaticSizeFollowsDensityAndExplicitSizeIsClamped() {
        let automatic = PDFWatermark.fontSize(page: page, density: 3, requested: 0)
        XCTAssertEqual(automatic, min(page.width, page.height) / 3 * 0.12, accuracy: 0.01)
        XCTAssertEqual(PDFWatermark.fontSize(page: page, density: 3, requested: 18), 18)
        XCTAssertEqual(PDFWatermark.fontSize(page: page, density: 3, requested: 200), 72)
        XCTAssertEqual(PDFWatermark.fontSize(page: page, density: 3, requested: 2), 8)
    }

    func testHeaderAndFooterStayInsideThePage() {
        let header = PDFWatermark.band(page: page, placement: .header, fontSize: 16)
        let footer = PDFWatermark.band(page: page, placement: .footer, fontSize: 16)
        XCTAssertGreaterThan(header.minY, 0)
        XCTAssertLessThan(header.maxY, page.height / 2)
        XCTAssertGreaterThan(footer.minY, page.height / 2)
        XCTAssertLessThanOrEqual(footer.maxY, page.height)
        XCTAssertEqual(header.width, footer.width)
        XCTAssertEqual(PDFWatermark.band(page: page, placement: .tile, fontSize: 16), CGRect(origin: .zero, size: page))
    }
}
