#if targetEnvironment(simulator)
import UIKit
import XCTest
@testable import iToolbox

final class WordOcclusionTests: XCTestCase {
    private let size = CGSize(width: 160, height: 112)

    private func compose(_ lines: [WordLine], shapes: [WordShape] = [],
                         draw: (CGContext) -> Void) throws -> WordPage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(UIColor.black.cgColor)
            draw(context)
        }
        return try PDFWordArtwork.compose(XCTUnwrap(image.cgImage), points: size, lines: lines, shapes: shapes)
    }

    // A separate editable amount keeps a rejected run on the mixed-page path.
    private var amount: WordLine {
        WordLine(text: "17.25", rect: CGRect(x: 8, y: 80, width: 50, height: 20),
                 fontSize: 20, bold: false, color: 0)
    }

    private func drawAmount(_ context: CGContext) {
        context.setFillColor(UIColor.black.cgColor)
        for x in [12, 23, 40, 51] {
            context.fill(CGRect(x: x, y: 82, width: 3, height: 16))
        }
        context.fill(CGRect(x: 32, y: 95, width: 3, height: 3))
    }

    func testSingleCoveredDigitStaysInArtworkWithoutLosingTheAmount() throws {
        for count in [2, 4, 8] {
            let text = String(repeating: "1", count: count - 1) + "7"
            let line = WordLine(text: text, rect: CGRect(x: 4, y: 6, width: 11 * count, height: 20),
                                fontSize: 20, bold: false, color: 0)
            for mask in [nil, UIColor.black, UIColor.white] {
                let page = try compose([line, amount]) { context in
                    for i in 0..<count {
                        context.fill(CGRect(x: 9 + i * 11, y: 8, width: 2, height: 16))
                    }
                    if let mask {
                        context.setFillColor(mask.cgColor)
                        context.fill(CGRect(x: 4 + (count - 1) * 11, y: 4, width: 11, height: 24))
                    }
                    drawAmount(context)
                }
                XCTAssertEqual(page.lines.map(\.text), mask == nil ? [text, amount.text] : [amount.text])
                XCTAssertEqual(page.graphics.isEmpty, mask == nil)
                if mask != nil {
                    XCTAssertTrue(page.graphics.contains { $0.rect.contains(CGPoint(x: 10, y: 12)) })
                }
            }
        }
    }

    func testMaskCoveringOnlyTheInkOfTheLastDigitDoesNotBecomeADigit() throws {
        for mask in [UIColor.black, UIColor.white] {
            let page = try compose([amount]) { context in
                drawAmount(context)
                // Both side bearings are still white. The rectangle covers
                // only the cap height, not the whole PDFKit line box.
                context.setFillColor(mask.cgColor)
                context.fill(CGRect(x: 49, y: 82, width: 7, height: 16))
            }
            XCTAssertTrue(page.lines.isEmpty)
            XCTAssertEqual(page.graphics.count, 1)
        }
    }

    func testNarrowFinalLetterCannotBorrowInkFromItsPredecessor() throws {
        let line = WordLine(text: "XI", rect: CGRect(x: 20, y: 12, width: 26, height: 20),
                            fontSize: 20, bold: false, color: 0)
        for mask in [nil, UIColor.white, UIColor.black] {
            let page = try compose([line, amount]) { context in
                context.fill(CGRect(x: 22, y: 17, width: 3, height: 12))
                context.fill(CGRect(x: 36, y: 17, width: 4, height: 12))
                context.fill(CGRect(x: 42, y: 17, width: 2, height: 12))
                if let mask {
                    context.setFillColor(mask.cgColor)
                    context.fill(CGRect(x: 40, y: 17, width: 6, height: 12))
                }
                drawAmount(context)
            }
            XCTAssertEqual(page.lines.map(\.text), mask == nil ? [line.text, amount.text] : [amount.text])
        }
    }

    func testColourDetailInsideAnOtherwiseUniformLogoIsPreserved() throws {
        let rect = CGRect(x: 20, y: 20, width: 100, height: 40)
        let shape = WordShape(rect: rect, fill: 0, stroke: nil, lineWidth: 0)
        let page = try compose([amount], shapes: [shape]) { context in
            context.fill(rect)
            context.setFillColor(UIColor.red.cgColor)
            context.fill(CGRect(x: 64, y: 28, width: 8, height: 8))
            drawAmount(context)
        }
        XCTAssertEqual(page.lines, [amount])
        XCTAssertTrue(page.shapes.isEmpty)
        XCTAssertEqual(page.graphics.map(\.rect), [rect])
    }

    func testSolidBannerIsEditableButEvenOneWhiteColumnRemainsInTheLogo() throws {
        let banner = CGRect(x: 20, y: 20, width: 100, height: 40)
        let shape = WordShape(rect: banner, fill: 0, stroke: nil, lineWidth: 0)
        for gap in [0, 1, 10] {
            let page = try compose([amount], shapes: [shape]) { context in
                context.fill(banner)
                if gap > 0 {
                    context.setFillColor(UIColor.white.cgColor)
                    context.fill(CGRect(x: 60, y: 20, width: gap, height: 40))
                }
                drawAmount(context)
            }
            XCTAssertEqual(page.lines, [amount])
            XCTAssertEqual(page.shapes.count, gap == 0 ? 1 : 0)
            if gap == 0 {
                XCTAssertTrue(page.graphics.isEmpty)
            } else if gap == 1 {
                XCTAssertEqual(page.graphics.map(\.rect), [banner])
            } else {
                XCTAssertEqual(page.graphics.map(\.rect), [
                    CGRect(x: 20, y: 20, width: 40, height: 40),
                    CGRect(x: 70, y: 20, width: 50, height: 40)
                ])
            }
        }
    }

    func testThinFilledRuleOnFractionalCoordinatesBecomesEditableShapeWithoutRasterGhost() throws {
        // 1.8 pt divider bar rendered at ~2.85x covers fractional top/bottom
        // rows; its solid interior and antialiased boundary should still
        // promote cleanly to DrawingML without leaving 1 px PNG slivers.
        let ruleRect = CGRect(x: 12.2, y: 36.4, width: 135.6, height: 1.8)
        let shape = WordShape(rect: ruleRect, fill: 0x366092, stroke: nil, lineWidth: 0)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(UIColor(red: 0x36 / 255.0, green: 0x60 / 255.0, blue: 0x92 / 255.0, alpha: 1).cgColor)
            context.fill(ruleRect)
            drawAmount(context)
        }
        let page = try PDFWordArtwork.compose(XCTUnwrap(image.cgImage), points: size, lines: [amount], shapes: [shape])
        XCTAssertEqual(page.lines, [amount])
        XCTAssertEqual(page.shapes.count, 1)
        XCTAssertEqual(page.shapes.first?.rect, ruleRect)
        XCTAssertEqual(page.shapes.first?.fill, 0x366092)
        XCTAssertTrue(page.graphics.isEmpty)
    }
}
#endif
