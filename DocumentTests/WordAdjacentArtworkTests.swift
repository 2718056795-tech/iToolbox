#if targetEnvironment(simulator)
import UIKit
import XCTest
@testable import iToolbox

final class WordAdjacentArtworkTests: XCTestCase {
    func testCapHeightStemIsRecoveredWithoutRemovingTheTableRule() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 120, height: 80)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let c = renderer.cgContext
            c.setFillColor(UIColor.white.cgColor)
            c.fill(CGRect(origin: .zero, size: size))
            c.setFillColor(UIColor.black.cgColor)
            c.fill(CGRect(x: 10, y: 5, width: 2, height: 70))
            // Displaced text box starts after the first full-height stem.
            c.fill(CGRect(x: 16, y: 25, width: 5, height: 30))
            c.fill(CGRect(x: 13, y: 28, width: 4, height: 3))
            c.fill(CGRect(x: 28, y: 25, width: 19, height: 4))
            c.fill(CGRect(x: 42, y: 29, width: 4, height: 26))
        }
        let line = WordLine(text: "17", rect: CGRect(x: 25, y: 25, width: 36, height: 30),
                            fontSize: 42, bold: false, color: 0)
        let page = try PDFWordArtwork.compose(XCTUnwrap(image.cgImage), points: size, lines: [line])
        XCTAssertEqual(page.lines.first?.rect.minX, 13)
        XCTAssertEqual(page.graphics.count, 1)
        XCTAssertEqual(page.graphics.first?.rect, CGRect(x: 10, y: 5, width: 2, height: 70))
    }

    func testAdjacentOutlinedContentIsNotErasedWithFullWidthRun() throws {
        // A two-pixel white gap separates a vector mark from a CJK text
        // box. A glyph recovery search across the gap would eat the mark.
        let size = CGSize(width: 100, height: 60)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let c = renderer.cgContext
            c.setFillColor(UIColor.white.cgColor)
            c.fill(CGRect(origin: .zero, size: size))
            c.setFillColor(UIColor.black.cgColor)
            c.fill(CGRect(x: 30, y: 22, width: 8, height: 15))
            for x in [42, 62] { c.fill(CGRect(x: CGFloat(x), y: 22, width: 6, height: 15)) }
        }
        let line = WordLine(text: "单位", rect: CGRect(x: 40, y: 20, width: 40, height: 20),
                            fontSize: 20, bold: false, color: 0)
        let page = try PDFWordArtwork.compose(XCTUnwrap(image.cgImage), points: size, lines: [line])
        XCTAssertEqual(page.lines, [line])
        XCTAssertEqual(page.graphics.count, 1)
        XCTAssertEqual(page.graphics.first?.rect, CGRect(x: 30, y: 22, width: 8, height: 15))
    }
}
#endif
