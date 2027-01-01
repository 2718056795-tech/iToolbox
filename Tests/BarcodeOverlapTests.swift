import XCTest
@testable import ToolboxCore

final class BarcodeOverlapTests: XCTestCase {
    func testOverlappingRepeatsAreOneMarkAndSeparatedLabelsStayDistinct() {
        let first = CGRect(x: 0.10, y: 0.40, width: 0.70, height: 0.12)
        let again = CGRect(x: 0.12, y: 0.41, width: 0.66, height: 0.10)
        let beside = CGRect(x: 0.10, y: 0.10, width: 0.70, height: 0.12)
        XCTAssertTrue(BarcodeOverlap.sameMark(first, again))
        XCTAssertFalse(BarcodeOverlap.sameMark(first, beside))
        XCTAssertFalse(BarcodeOverlap.sameMark(first, .zero))
    }
}
