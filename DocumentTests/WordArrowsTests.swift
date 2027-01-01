#if targetEnvironment(simulator)
import UIKit
import XCTest
@testable import iToolbox

final class WordArrowsTests: XCTestCase {
    private func compose(_ line: WordLine, scale: CGFloat = 1, draw: (CGContext) -> Void) throws -> WordPage {
        try compose([line], scale: scale, draw: draw)
    }

    private func compose(_ lines: [WordLine], scale: CGFloat, draw: (CGContext) -> Void) throws -> WordPage {
        let size = CGSize(width: 220, height: 80)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(UIColor.black.cgColor)
            draw(context)
        }
        return try PDFWordArtwork.compose(XCTUnwrap(image.cgImage), points: size, lines: lines)
    }

    private func arrow(_ context: CGContext, x: CGFloat) {
        context.move(to: CGPoint(x: x, y: 39))
        context.addLine(to: CGPoint(x: x + 32, y: 39))
        context.addLine(to: CGPoint(x: x + 32, y: 34))
        context.addLine(to: CGPoint(x: x + 40, y: 40))
        context.addLine(to: CGPoint(x: x + 32, y: 46))
        context.addLine(to: CGPoint(x: x + 32, y: 41))
        context.addLine(to: CGPoint(x: x, y: 41))
        context.closePath()
        context.fillPath()
    }

    private func smallArrow(_ context: CGContext, tip: CGFloat, length: CGFloat, rise: CGFloat) {
        let tail = tip - length
        context.move(to: CGPoint(x: tail, y: 39.5 + rise))
        context.addLine(to: CGPoint(x: tip - 5, y: 39.5))
        context.addLine(to: CGPoint(x: tip - 5, y: 37))
        context.addLine(to: CGPoint(x: tip, y: 40))
        context.addLine(to: CGPoint(x: tip - 5, y: 43))
        context.addLine(to: CGPoint(x: tip - 5, y: 40.5))
        context.addLine(to: CGPoint(x: tail, y: 40.5 + rise))
        context.closePath()
        context.fillPath()
    }

    func testShortAndSlopingArrowsBesideTypesetLabelsKeepTheirFullExtent() throws {
        let cases: [(CGFloat, CGFloat, CGFloat)] = [
            (12, 32, 0), (12, 32, 6), (12, 12, 0), (18, 12, 0), (18, 18, 0)
        ]
        let label = "TOTAL" as NSString
        for (size, length, rise) in cases {
            let font = try XCTUnwrap(UIFont(name: "Helvetica", size: size))
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
            let origin = CGPoint(x: 80, y: 30)
            let rect = CGRect(origin: origin, size: label.size(withAttributes: attributes))
            let line = WordLine(text: label as String, rect: rect, fontSize: size, bold: false, color: 0)
            let page = try compose(line, scale: 3) { context in
                smallArrow(context, tip: 78, length: length, rise: rise)
                label.draw(at: origin, withAttributes: attributes)
            }
            XCTAssertEqual(page.lines.map(\.text), ["TOTAL"])
            XCTAssertEqual(try XCTUnwrap(page.lines.first).rect.minX, 80, accuracy: 0.5)
            XCTAssertEqual(page.graphics.count, 1)
            let mark = try XCTUnwrap(page.graphics.first)
            XCTAssertEqual(mark.rect.minX, 78 - length, accuracy: 0.5)
            XCTAssertEqual(mark.rect.maxX, 78, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(mark.rect.height, rise + 3)
        }
    }

    func testMultipleDisplacedDigitsAndDecimalLeaveNoDuplicateInk() throws {
        // The reported box starts after both leading digits and the point.
        let line = WordLine(text: "17.25", rect: CGRect(x: 110, y: 30, width: 20, height: 20),
                            fontSize: 20, bold: false, color: 0)
        let page = try compose(line, scale: 3) { context in
            smallArrow(context, tip: 82, length: 12, rise: 0)
            for x in [84, 94, 111, 123] {
                context.fill(CGRect(x: x, y: 32, width: 5, height: 16))
            }
            context.fill(CGRect(x: 104, y: 45, width: 3, height: 3))
        }
        let restored = try XCTUnwrap(page.lines.first)
        XCTAssertEqual(restored.text, line.text)
        XCTAssertEqual(restored.rect.minX, 84)
        XCTAssertEqual(page.graphics.map(\.rect), [CGRect(x: 70, y: 37, width: 12, height: 6)])
    }

    func testJoinedArtworkDoesNotLeaveASecondCopyOfTheLabel() throws {
        let line = WordLine(text: "17", rect: CGRect(x: 80, y: 30, width: 22, height: 20),
                            fontSize: 20, bold: false, color: 0)
        let page = try compose(line) { context in
            smallArrow(context, tip: 80, length: 32, rise: 6)
            context.fill(CGRect(x: 80, y: 32, width: 3, height: 16))
            context.fill(CGRect(x: 95, y: 32, width: 3, height: 16))
        }
        XCTAssertTrue(page.lines.isEmpty)
        XCTAssertEqual(page.graphics.map(\.rect), [CGRect(x: 0, y: 0, width: 220, height: 80)])
    }

    func testSeparateDecimalAndAdjacentRunsKeepTheirOwnPositions() throws {
        let lines = [
            WordLine(text: "17", rect: CGRect(x: 82, y: 30, width: 19, height: 20),
                     fontSize: 20, bold: false, color: 0),
            WordLine(text: ".", rect: CGRect(x: 103, y: 45, width: 5, height: 3),
                     fontSize: 20, bold: false, color: 0),
            WordLine(text: "25", rect: CGRect(x: 110, y: 30, width: 20, height: 20),
                     fontSize: 20, bold: false, color: 0)
        ]
        let page = try compose(lines, scale: 3) { context in
            for x in [84, 94, 111, 123] {
                context.fill(CGRect(x: x, y: 32, width: 4, height: 16))
            }
            context.fill(CGRect(x: 104, y: 45, width: 3, height: 3))
        }
        XCTAssertEqual(page.lines, lines)
        XCTAssertTrue(page.graphics.isEmpty)
    }

    func testBothTipAndShaftNextToAnEditableAmountSurvive() throws {
        let line = WordLine(text: "17.25", rect: CGRect(x: 80, y: 30, width: 50, height: 20),
                            fontSize: 20, bold: false, color: 0)
        for scale: CGFloat in [1, 3] {
            let page = try compose(line, scale: scale) { context in
                arrow(context, x: 38)
                arrow(context, x: 132)
                for x in [84, 95, 112, 123] {
                    context.fill(CGRect(x: x, y: 32, width: 3, height: 16))
                }
                context.fill(CGRect(x: 104, y: 45, width: 3, height: 3))
            }
            XCTAssertEqual(page.lines, [line])
            XCTAssertEqual(page.graphics.map(\.rect), [
                CGRect(x: 38, y: 34, width: 40, height: 12),
                CGRect(x: 132, y: 34, width: 40, height: 12)
            ])
            for graphic in page.graphics {
                let image = try XCTUnwrap(UIImage(data: graphic.png)?.cgImage)
                XCTAssertEqual(image.width, Int(40 * scale))
                XCTAssertEqual(image.height, Int(12 * scale))
            }
        }
    }

    func testRecoverDisplacedLeadingDigitWithoutJoiningTheArrow() throws {
        let line = WordLine(text: "17", rect: CGRect(x: 92, y: 30, width: 22, height: 20),
                            fontSize: 20, bold: false, color: 0)
        let page = try compose(line) { context in
            arrow(context, x: 42)
            context.fill(CGRect(x: 84, y: 32, width: 3, height: 16))
            context.fill(CGRect(x: 95, y: 32, width: 10, height: 3))
            context.fill(CGRect(x: 101, y: 35, width: 3, height: 13))
        }
        let restored = try XCTUnwrap(page.lines.first)
        XCTAssertEqual(restored.text, line.text)
        XCTAssertEqual(restored.rect.minX, 84)
        XCTAssertEqual(page.graphics.map(\.rect), [CGRect(x: 42, y: 34, width: 40, height: 12)])
    }
}
#endif
