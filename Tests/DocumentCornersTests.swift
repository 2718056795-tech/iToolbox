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
