import Foundation
import XCTest
@testable import ToolboxCore

final class PDFPaintCoverageTests: XCTestCase {
    private let cell = CGRect(x: 16, y: 30, width: 64, height: 64)
    private let glyph = CGRect(x: 32, y: 52, width: 24, height: 24)
    private let speck = CGRect(x: 38, y: 63, width: 3, height: 2)

    func testCellDecorationRequiresIndependentInkRegardlessOfPaintOrder() {
        for regions in [[cell, speck], [speck, cell]] {
            var paper = PDFPaintBackdrop()
            for rect in regions { paper.add(rect, solid: true) }
            XCTAssertEqual(paper.evidence(for: glyph), .verifyInk)
            // Do not contaminate the other column or the following row.
            XCTAssertEqual(paper.evidence(for: glyph.offsetBy(dx: 120, dy: 0)), .paper)
            XCTAssertEqual(paper.evidence(for: glyph.offsetBy(dx: 0, dy: 70)), .paper)
            XCTAssertEqual(paper.evidence(for: glyph.offsetBy(dx: 20, dy: 0)), .uniform)
        }
        var paper = PDFPaintBackdrop()
        paper.add(speck, solid: true)
        XCTAssertEqual(paper.evidence(for: glyph, shaded: true), .verifyInk)
        paper.add(speck.offsetBy(dx: 10, dy: 0), solid: true)
        XCTAssertEqual(paper.evidence(for: glyph), .verifyInk)
    }

    func testTightPanelEdgesCannotAuthenticateInvisibleText() throws {
        for side in [320, 4096] {
            let page = CGRect(x: 0, y: 0, width: side, height: side)
            let padding = try XCTUnwrap(PDFPaintBackdrop.samplePadding(media: page, crop: page))
            XCTAssertEqual(padding, side == 320 ? 0.25 : 2)
            let sample = glyph.insetBy(dx: -padding, dy: -padding)
            var panel = PDFPaintBackdrop()
            panel.add(glyph.insetBy(dx: -0.1, dy: -0.1), solid: true)
            XCTAssertEqual(panel.evidence(for: glyph), .uniform)
            XCTAssertEqual(panel.evidence(for: sample), .verifyInk)
            var narrow = PDFPaintBackdrop()
            narrow.add(glyph.insetBy(dx: 2, dy: 0.5), solid: true)
            XCTAssertEqual(narrow.evidence(for: sample), .verifyInk)
            var band = PDFPaintBackdrop()
            band.add(cell, solid: true)
            XCTAssertEqual(band.evidence(for: sample), .uniform)
        }
    }

    func testFlatTableBandsAreNotPicturesOrComplexPaths() {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        var paper = PDFPaintBackdrop()
        paper.add(page, solid: true)
        for row in 0..<30 {
            for column in 0..<6 {
                let area = CGRect(x: 18 + column * 90, y: 18 + row * 26, width: 90, height: 26)
                paper.add(area, solid: true)
                paper.add(CGRect(x: area.minX, y: area.maxY, width: area.width, height: 0.5))
            }
        }
        XCTAssertTrue(paper.withinBudget(characters: 30 * 6 * 8))
        for row in 0..<30 {
            for column in 0..<6 {
                for i in 0..<8 {
                    let box = CGRect(x: 23 + column * 90 + i * 10, y: 23 + row * 26, width: 10, height: 16)
                    XCTAssertEqual(paper.evidence(for: box), .uniform)
                }
            }
        }
        var photo = PDFPaintBackdrop()
        photo.add(cell)
        XCTAssertEqual(photo.evidence(for: glyph), .verifyInk)
    }

    func testIsolatedRuleCannotSupplyContrastButKeepsVisibleStrokes() {
        var paper = PDFPaintBackdrop()
        let rule = CGRect(x: 0, y: 62, width: 320, height: 1)
        paper.add(rule, solid: true)
        guard case .exclude(let cut) = paper.evidence(for: glyph) else { return XCTFail("Missing rule mask") }
        XCTAssertEqual(cut, CGRect(x: 32, y: 62, width: 24, height: 1))
        // Simulate a quarter turn after translating to raster coordinates.
        for vertical in [false, true] {
            var samples = [UInt8](repeating: 255, count: 40 * 48)
            let region = CGRect(x: 4, y: 20, width: 24, height: 24)
            let mark = vertical ? CGRect(x: 12.25, y: 20, width: 1, height: 24)
                                : CGRect(x: 4, y: 32.25, width: 24, height: 1)
            func contrast(_ mask: CGRect?) -> Bool {
                samples.withUnsafeBytes {
                    PDFPaintBackdrop.hasContrast($0, width: 40, height: 48, in: region, excluding: mask)
                }
            }
            for y in 20..<44 {
                for x in 4..<28 where vertical ? (11...14).contains(x) : (31...34).contains(y) {
                    samples[(47 - y) * 40 + x] = 0
                }
            }
            XCTAssertTrue(contrast(nil))
            XCTAssertFalse(contrast(mark))
            samples[(47 - 25) * 40 + 7] = 243
            XCTAssertFalse(contrast(mark))
            samples[(47 - 25) * 40 + 7] = 242
            XCTAssertTrue(contrast(mark))
            XCTAssertFalse(contrast(region))
        }
    }

    func testUnboundedOrExcessivePaintFailsClosed() {
        var paper = PDFPaintBackdrop()
        paper.add(.null)
        paper.add(.zero)
        XCTAssertTrue(paper.isEmpty)
        for _ in 0..<2_048 { paper.add(cell, solid: true) }
        XCTAssertTrue(paper.withinBudget(characters: 976))
        XCTAssertFalse(paper.withinBudget(characters: 977))
        XCTAssertFalse(paper.withinBudget(characters: Int.max))
        paper.add(speck)
        XCTAssertFalse(paper.withinBudget(characters: 1))
        var unknown = PDFPaintBackdrop()
        unknown.add(.infinite)
        XCTAssertFalse(unknown.withinBudget(characters: 1))
        Data([0, 255]).withUnsafeBytes { bytes in
            XCTAssertFalse(PDFPaintBackdrop.hasContrast(bytes, width: 2, height: 2,
                                                         in: CGRect(x: 0, y: 0, width: 2, height: 2), excluding: nil))
        }
    }
}
