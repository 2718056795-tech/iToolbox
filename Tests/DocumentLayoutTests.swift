import XCTest
@testable import ToolboxCore

final class DocumentLayoutTests: XCTestCase {
    func testReaderCoordinatesAccountForRotationAndExistingCrop() throws {
        let box = CGRect(x: 40, y: 30, width: 100, height: 200)
        var crop = DocumentCrop(all: 0)
        crop.top = 0.25
        XCTAssertEqual(crop.bounds(in: box, rotation: 0), CGRect(x: 40, y: 30, width: 100, height: 150))
        XCTAssertEqual(crop.bounds(in: box, rotation: 90), CGRect(x: 65, y: 30, width: 75, height: 200))
        XCTAssertEqual(crop.bounds(in: box, rotation: 180), CGRect(x: 40, y: 80, width: 100, height: 150))
        XCTAssertEqual(crop.bounds(in: box, rotation: -90), CGRect(x: 40, y: 30, width: 75, height: 200))
        XCTAssertNil(crop.bounds(in: box, rotation: 45))
        crop.right = 0.41
        XCTAssertNil(crop.bounds(in: box, rotation: 0))
    }

    func testSizeLabelsNeverReportNegativeZeroOrFullReduction() {
        XCTAssertEqual(DocumentSizeChange(before: 500, after: 500), .unchanged)
        XCTAssertEqual(DocumentSizeChange(before: 10000, after: 9999), .reduced("<0.1%"))
        XCTAssertEqual(DocumentSizeChange(before: 2000, after: 1500), .reduced("25%"))
        XCTAssertEqual(DocumentSizeChange(before: 1000, after: 1050), .increased("5%"))
        XCTAssertNotEqual(DocumentSizeChange(before: Int.max, after: 1), .reduced("100%"))
    }
}
