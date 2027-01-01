import Foundation
import XCTest
@testable import ToolboxCore

final class DocumentCornersTests: XCTestCase {
    private func rectangle(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> DocumentCorners? {
        DocumentCorners(topLeft: CGPoint(x: x, y: y + h), topRight: CGPoint(x: x + w, y: y + h),
                        bottomRight: CGPoint(x: x + w, y: y), bottomLeft: CGPoint(x: x, y: y))
    }

    func testCoordinatesPreserveImageAxisAndRespectImageOffset() throws {
        let region = try XCTUnwrap(rectangle(0.1, 0.1, 0.7, 0.8))
        XCTAssertEqual(region.area, 0.56, accuracy: 0.00001)
        let extent = CGRect(x: 50, y: -10, width: 900, height: 1200)
        let top = region.point(region.topLeft, in: extent)
        XCTAssertEqual(top.x, 140, accuracy: 0.00001)
        XCTAssertEqual(top.y, 1070, accuracy: 0.00001)
        XCTAssertEqual(region.point(region.bottomLeft, in: extent).y, 110, accuracy: 0.00001)
    }

    func testNestedTableIsNotThePageAndTwoDocumentsNeedReview() throws {
        let exterior = try XCTUnwrap(rectangle(0.04, 0.04, 0.88, 0.88))
        let faint = try XCTUnwrap(rectangle(0.05, 0.06, 0.86, 0.83))
        let table = try XCTUnwrap(rectangle(0.1, 0.2, 0.68, 0.45))
        XCTAssertEqual(DocumentCorners.select([table, faint, exterior]), exterior)
        let left = try XCTUnwrap(rectangle(0.02, 0.06, 0.44, 0.8))
        let right = try XCTUnwrap(rectangle(0.53, 0.06, 0.45, 0.8))
        XCTAssertNil(DocumentCorners.select([left, right]))
        XCTAssertNil(DocumentCorners.select([]))
    }

    func testKeystoneUsesMeasuredEdgesInPixelsIncludingLandscape() throws {
        // Same synthetic photograph as the Vision / Core Image regression.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x / 1024, y: 1 - y / 1400)
        }
        let page = try XCTUnwrap(DocumentCorners(
            topLeft: point(170, 120), topRight: point(866, 180),
            bottomRight: point(962, 1260), bottomLeft: point(65, 1186)))
        let extent = CGRect(x: 43, y: -29, width: 1024, height: 1400)
        XCTAssertEqual(page.rectifiedSize(in: extent), CGSize(width: 799, height: 1078))
        func rotate(_ p: CGPoint) -> CGPoint { CGPoint(x: p.y, y: 1 - p.x) }
        let rotated = try XCTUnwrap(DocumentCorners(
            topLeft: rotate(page.bottomLeft), topRight: rotate(page.topLeft),
            bottomRight: rotate(page.topRight), bottomLeft: rotate(page.bottomRight)))
        XCTAssertEqual(rotated.rectifiedSize(in: CGRect(x: 0, y: 0, width: 1400, height: 1024)),
                       CGSize(width: 1078, height: 799))
    }

    func testFrameDoesNotMaskThePageOrResolveAnAmbiguousPair() throws {
        let frame = try XCTUnwrap(rectangle(0, 0, 1, 1))
        let nearFrame = try XCTUnwrap(rectangle(0.003, 0.004, 0.994, 0.99))
        let page = try XCTUnwrap(rectangle(0.08, 0.1, 0.8, 0.77))
        XCTAssertNil(DocumentCorners.select([frame, nearFrame]))
        XCTAssertEqual(DocumentCorners.select([frame, page, nearFrame]), page)
        XCTAssertNil(frame.rectifiedSize(in: CGRect(x: 0, y: 0, width: 1024, height: 1400)))
        let left = try XCTUnwrap(rectangle(0.03, 0.1, 0.43, 0.8))
        let right = try XCTUnwrap(rectangle(0.52, 0.1, 0.43, 0.8))
        XCTAssertNil(DocumentCorners.select([frame, left, right]))
    }

    func testPixelGridRejectsUnsafeExtentsAndKeepsRealNearEdgeSheets() throws {
        let page = try XCTUnwrap(rectangle(0.02, 0.015, 0.96, 0.97))
        XCTAssertEqual(DocumentCorners.select([page]), page)
        XCTAssertEqual(page.rectifiedSize(in: CGRect(x: 0, y: 0, width: 800, height: 1200)),
                       CGSize(width: 768, height: 1164))
        XCTAssertNil(page.rectifiedSize(in: .null))
        XCTAssertNil(page.rectifiedSize(in: .infinite))
        XCTAssertNil(page.rectifiedSize(in: CGRect(x: CGFloat.nan, y: 0, width: 800, height: 1200)))
        XCTAssertNil(page.rectifiedSize(in: CGRect(x: 0, y: 0, width: 32, height: 200)))
        XCTAssertNil(page.rectifiedSize(in: CGRect(x: 0, y: 0, width: 200, height: 9000)))
    }

    func testRejectsBadDetectionsBeforeAllocatingPixels() {
        XCTAssertNil(rectangle(0, 0, 0.2, 0.4))
        XCTAssertNil(rectangle(0, 0, 2, 1))
        XCTAssertNil(rectangle(0, .nan, 0.6, 0.9))
        XCTAssertNil(rectangle(0, 0, 0.8, .infinity))
        XCTAssertNil(DocumentCorners(topLeft: CGPoint(x: 0, y: 1), topRight: CGPoint(x: 1, y: 1),
                                     bottomRight: CGPoint(x: 0, y: 0), bottomLeft: CGPoint(x: 1, y: 0)))
        XCTAssertNil(DocumentCorners(topLeft: CGPoint(x: 0, y: 1), topRight: CGPoint(x: 1, y: 1),
                                     bottomRight: CGPoint(x: 0.1, y: 0.9), bottomLeft: CGPoint(x: 0, y: 0)))
    }
}
