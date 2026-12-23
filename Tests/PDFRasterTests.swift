import Foundation
import XCTest
@testable import ToolboxCore

final class PDFRasterTests: XCTestCase {
    func testCropIntersectionAndIndependentClockwiseRotations() throws {
        let media = CGRect(x: 10, y: 20, width: 240, height: 300)
        let crop = CGRect(x: -20, y: 60, width: 130, height: 150)
        let first = try XCTUnwrap(PDFRaster.png.layout(
            mediaBox: media, cropBox: crop, sourceRotation: 90, rotation: 0))
        XCTAssertEqual(first.crop, CGRect(x: 10, y: 60, width: 100, height: 150))
        XCTAssertEqual(first.target, CGRect(x: 0, y: 0, width: 450, height: 300))
        for adjustment in [90, 270, -90] {
            let edited = try XCTUnwrap(PDFRaster.png.layout(
                mediaBox: media, cropBox: crop, sourceRotation: 90, rotation: adjustment))
            XCTAssertEqual(edited.target.size, CGSize(width: 300, height: 450))
        }
    }

    func testGridAndPreviewKeepTheSameVisibleAreaAsPNG() throws {
        let media = CGRect(x: 20, y: 20, width: 240, height: 300)
        let crop = CGRect(x: 0, y: 60, width: 120, height: 150)
        for (mode, edge) in [(PDFRaster.thumbnail, 384), (.preview, 2880), (.png, 450), (.recognition, 600)] {
            let size = CGFloat(edge)
            let page = try XCTUnwrap(mode.layout(mediaBox: media, cropBox: crop, sourceRotation: 270, rotation: 90))
            XCTAssertEqual(page.crop, CGRect(x: 20, y: 60, width: 100, height: 150))
            XCTAssertEqual(page.target.size, CGSize(width: size * 2 / 3, height: size))
        }
    }

    func testBoundsAndScaleLimits() {
        let tall = CGRect(x: 0, y: 0, width: 500, height: 1101)
        XCTAssertEqual(PDFRaster.png.layout(mediaBox: tall, cropBox: tall, sourceRotation: 0,
                                             rotation: 90)?.target.size, CGSize(width: 2400, height: 1090))
        XCTAssertEqual(PDFRaster.recognition.layout(mediaBox: tall, cropBox: tall, sourceRotation: 0,
                                                     rotation: 0)?.target.height, 2048)
        let invalid: [CGRect] = [
            .null, .zero, .infinite, CGRect(x: 700, y: 50, width: 12, height: 20),
            CGRect(x: CGFloat.nan, y: 0, width: 50, height: 100)
        ]
        for box in invalid {
            XCTAssertNil(PDFRaster.png.layout(mediaBox: tall, cropBox: box, sourceRotation: 0, rotation: 0))
        }
    }
}
