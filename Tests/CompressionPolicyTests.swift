import Foundation
import XCTest
@testable import ToolboxCore

final class CompressionPolicyTests: XCTestCase {
    func testScanMustCoverVisiblePageWithoutCropping() {
        let page = CGRect(x: -30, y: 18, width: 600, height: 800)
        let scan = page.insetBy(dx: 32, dy: 42)
        XCTAssertTrue(CompressionPolicy.coversPage(page, page: page, clip: page))
        XCTAssertTrue(CompressionPolicy.coversPage(scan, page: page, clip: scan))
        for small in [CGRect(x: 0, y: 50, width: 150, height: 75), page.offsetBy(dx: 15, dy: 0),
                      page.insetBy(dx: -100, dy: -100), .zero, .null, .infinite,
                      CGRect(x: CGFloat.nan, y: 0, width: 600, height: 800)] {
            XCTAssertFalse(CompressionPolicy.coversPage(small, page: page, clip: page))
        }
        XCTAssertFalse(CompressionPolicy.coversPage(page, page: page, clip: scan))
        XCTAssertFalse(CompressionPolicy.coversPage(scan, page: page, clip: .null))
    }

    func testSmallPhysicalPageRetainsPixelsAndSmallOriginalHasQualityFloor() throws {
        let paper = CGRect(x: 0, y: 0, width: 120, height: 60)
        for (limit, pixels) in [(480, 480), (1440, 1440), (2400, 2000)] {
            let output = try XCTUnwrap(PDFRaster.compression.layout(mediaBox: paper, cropBox: paper,
                sourceRotation: 0, rotation: 0, maximumEdge: limit))
            XCTAssertEqual(output.target.width, CGFloat(pixels))
            XCTAssertEqual(output.target.height, CGFloat(pixels) / 2)
        }
        for setting in CompressionPolicy.photos + CompressionPolicy.scans {
            XCTAssertGreaterThanOrEqual(CompressionPolicy.quality(setting.quality, pixels: 480), 0.72)
            XCTAssertEqual(CompressionPolicy.quality(setting.quality, pixels: 1520), setting.quality)
        }
        XCTAssertFalse(CompressionPolicy.atQualityFloor(0.83, pixels: 480))
        XCTAssertTrue(CompressionPolicy.atQualityFloor(0.72, pixels: 480))
        XCTAssertFalse(CompressionPolicy.atQualityFloor(0.72, pixels: 1520))
    }

    func testStreamingComparisonPreservesBoundariesAndUnicode() throws {
        let progress = Progress(totalUnitCount: 1)
        let examples = ["", " \t", "金额\u{a0}123", "\r\n金额   123\n", "金 额123", "金额 12 3",
                        "café", " cafe\u{301} ", "1 23", "12 3", "1 23 4"]
        for lhs in examples {
            for rhs in examples {
                XCTAssertEqual(try CompressionPolicy.sameWords(lhs, rhs, progress: progress),
                               lhs.split(whereSeparator: \.isWhitespace) == rhs.split(whereSeparator: \.isWhitespace))
            }
        }
    }

    func testDensePageComparesLastWordAndHonorsCancellation() throws {
        let progress = Progress(totalUnitCount: 1)
        let dense = String(repeating: "1 ", count: 200_000)
        XCTAssertTrue(try CompressionPolicy.sameWords(dense, dense + " ", progress: progress))
        XCTAssertFalse(try CompressionPolicy.sameWords(dense + "2", dense + "3", progress: progress))
        progress.cancel()
        XCTAssertThrowsError(try CompressionPolicy.sameWords("", "", progress: progress)) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
}
