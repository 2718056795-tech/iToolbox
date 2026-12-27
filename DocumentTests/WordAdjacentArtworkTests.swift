#if targetEnvironment(simulator)
import UIKit
import XCTest
@testable import iToolbox

final class WordAdjacentArtworkTests: XCTestCase {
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
