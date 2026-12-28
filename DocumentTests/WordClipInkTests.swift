#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class WordClipInkTests: XCTestCase {
    private static func document(_ content: String, boxes: String = "/MediaBox [0 0 320 180]") throws -> PDFDocument {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R \(boxes) /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        ]
        var data = "%PDF-1.5\n"
        var xref = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", data.utf8.count)
            data += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = data.utf8.count
        data += "\(xref)trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return try XCTUnwrap(PDFDocument(data: Data(data.utf8)))
    }

    private func check(_ body: String, text: String, expected: Bool, boxes: String = "/MediaBox [0 0 320 180]",
                       extra: String = "", glyphsExpected: Bool? = nil, line: UInt = #line) throws {
        let probe = body.replacingOccurrences(of: " W n", with: " n") + extra
        let paper = body.replacingOccurrences(of: "BT ", with: "BT 3 Tr ")
            .replacingOccurrences(of: "0 Tr ", with: "0 Tr 3 Tr ")
        let source = try Self.document(body, boxes: boxes)
        let other = try Self.document(probe, boxes: boxes)
        let background = try Self.document(paper, boxes: boxes)
        defer { withExtendedLifetime((source, other, background)) {} }
        let page = try XCTUnwrap(source.page(at: 0))
        XCTAssertEqual(try XCTUnwrap(page.string).filter { !$0.isWhitespace }, text, line: line)
        let a = try XCTUnwrap(other.page(at: 0)?.pageRef)
        let b = try XCTUnwrap(background.page(at: 0)?.pageRef)
        XCTAssertEqual(try PDFWordClipInk.verify(page, against: a, withoutText: b), expected, line: line)
        XCTAssertEqual(try PDFWordClipInk.verify(page, against: a, withoutText: b, comparison: .glyphs),
                       glyphsExpected ?? expected, line: line)
    }

    func testWhiteHeadingAndSmallEditableDecimalOnSeparateLines() throws {
        let heading = "q 0 0 0.6 rg 16 98 260 48 re f 1 g BT /F1 18 Tf 0 Tr 32 110 Td (TOTAL) Tj ET Q"
        let amount = "q 16 28 210 54 re W n BT /F1 9 Tf 32 54 Td [(-17.) 0 (25)] TJ ET Q"
        try check("\(heading) \(amount)", text: "TOTAL-17.25", expected: true)
    }

    func testLowercaseInkInTallMultilingualLineBoxes() throws {
        // Reproduce measured extents without depending on simulator font metrics.
        func ink(_ count: Int, span: Int) -> PDFWordClipInk.Ink {
            var result = PDFWordClipInk.Ink()
            for i in 0..<count { result.add(x: i / span, y: i % span) }
            return result
        }
        for letter in "aces" {
            XCTAssertTrue(ink(78, span: 11).visible(for: letter, width: 13, height: 38))
            XCTAssertTrue(ink(86, span: 12).visible(for: letter, width: 14, height: 37))
        }
        for symbol in "a7" {
            XCTAssertTrue(ink(13, span: 10).visible(for: symbol, width: 13, height: 38))
            XCTAssertFalse(ink(12, span: 10).visible(for: symbol, width: 13, height: 38))
            XCTAssertFalse(ink(72, span: 9).visible(for: symbol, width: 13, height: 38))
        }
        try check("q 16 28 210 54 re W n BT /F1 9 Tf 32 54 Td (aces, 17.25.) Tj ET Q",
                  text: "aces,17.25.", expected: true)
    }

    func testSmallPunctuationRequiresIndependentTwoDimensionalInk() throws {
        var dot = PDFWordClipInk.Ink()
        for (x, y) in [(1, 0), (0, 1), (1, 1), (2, 1), (1, 2)] { dot.add(x: x, y: y) }
        for symbol in ".,。．" {
            XCTAssertTrue(dot.visible(for: symbol, width: 30, height: 51))
            XCTAssertFalse(dot.visible(for: symbol, width: 40, height: 51))
        }
        for symbol in "a7-−+$¥" {
            XCTAssertFalse(dot.visible(for: symbol, width: 30, height: 51))
        }
        var rule = PDFWordClipInk.Ink()
        for x in 0..<12 { rule.add(x: x, y: 0) }
        XCTAssertFalse(rule.visible(for: ".", width: 30, height: 51))
        var speck = PDFWordClipInk.Ink()
        for i in 0..<3 { speck.add(x: i % 2, y: i / 2) }
        XCTAssertFalse(speck.visible(for: ".", width: 20, height: 32))
        speck.add(x: 1, y: 1)
        XCTAssertTrue(speck.visible(for: ".", width: 20, height: 32))
        XCTAssertFalse(speck.visible(for: ".", width: 30, height: 51))
    }

    func testInvisibleSignOrDecimalCannotUseInkFromVisibleDigits() throws {
        for value in ["1 g (-) Tj 0 g (17.25) Tj", "(-17) Tj 1 g (.) Tj 0 g (25) Tj"] {
            try check("BT /F1 24 Tf 32 54 Td \(value) ET", text: "-17.25", expected: false)
        }
        // The right edge cuts through the period even though most of the
        // amount and some of the period still have visible black ink.
        try check("q 24 24 38 56 re W n BT /F1 24 Tf 32 48 Td (17.) Tj ET Q", text: "17.", expected: false)
    }

    func testSmallContrastingMarksAndFaintInkDoNotAuthenticateBlackOnBlack() throws {
        let ground = "0 g 16 24 200 104 re f"
        let letter = "BT /F1 24 Tf 32 54 Td (I) Tj ET"
        // A mark under the vertical stroke really changes pixels when the
        // glyph is removed. A contrasting rule in the box is also insufficient.
        for mark in ["1 g 34.75 62 0.75 0.75 re f", "1 0 0 rg 30 62 16 0.5 re f",
                     "1 g 32 62 1 1 re f"] {
            try check("\(ground) \(mark) 0 g \(letter)", text: "I", expected: false)
        }
        try check("\(ground) 0.03 0.02 0.04 rg \(letter)", text: "I", expected: false)
        try check("\(ground) 1 g \(letter)", text: "I", expected: true)
        try check("1 g \(letter)", text: "I", expected: false)
    }

    func testCrossBandGlyphOnFractionalCropAndRotatedPage() throws {
        // At 512 pt across, the first band ends 160 pt above the crop
        // origin. Both halves of the stem straddle that boundary.
        let boxes = "/MediaBox [0 0 600 430] /CropBox [17.125 24.25 529.125 404.5]"
        let letter = "q 32 156 170 60 re W n BT /F1 24 Tf 48 175.5 Td (I) Tj ET Q"
        for angle in [0, 90] {
            try check(letter, text: "I", expected: true, boxes: "\(boxes) /Rotate \(angle)")
        }
        // Opaque white and transparency look identical on white paper.
        // Check the raw RGBA even in the last band, which contains no text.
        try check(letter, text: "I", expected: false, boxes: boxes,
                  extra: " 1 g 18.125 404.25 0.25 0.25 re f", glyphsExpected: true)
        try check(letter, text: "I", expected: false, boxes: boxes,
                  extra: " 0 g 18.125 184 0.25 0.5 re f", glyphsExpected: true)
        for angle in [0, 90, 180, 270] {
            let page = "\(boxes) /Rotate \(angle)"
            try check(letter, text: "I", expected: false, boxes: page,
                      extra: " 0 g 275 180 18 12 re f", glyphsExpected: true)
            try check(letter, text: "I", expected: false, boxes: page,
                      extra: " 1 g 48 182 12 6 re f", glyphsExpected: false)
        }
    }

    func testCommonSheetSizesAndSafetyLimit() throws {
        let amount = "BT /F1 12 Tf 32 54 Td (17.25) Tj ET"
        for size in ["595 842", "612 1008", "842 1191", "1191 842"] {
            try check(amount, text: "17.25", expected: true, boxes: "/MediaBox [0 0 \(size)]")
        }
        try check(amount, text: "17.25", expected: false, boxes: "/MediaBox [0 0 2000 2000]")
        try check(amount, text: "17.25", expected: false, boxes: "/MediaBox [0 0 2050 300]")
    }

    func testEmbeddedSystemFontsAgainstBlankPaper() throws {
        func render(_ text: String) throws -> PDFDocument {
            let canvas = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 320, height: 180))
            let data = canvas.pdfData { renderer in
                renderer.beginPage()
                (text as NSString).draw(at: CGPoint(x: 32, y: 54),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
            return try XCTUnwrap(PDFDocument(data: data))
        }
        let source = try render("合计 17.25")
        let blank = try render("")
        defer { withExtendedLifetime((source, blank)) {} }
        let page = try XCTUnwrap(source.page(at: 0))
        XCTAssertTrue(try XCTUnwrap(page.string).contains("17.25"))
        let ref = try XCTUnwrap(page.pageRef)
        let paper = try XCTUnwrap(blank.page(at: 0)?.pageRef)
        XCTAssertTrue(try PDFWordClipInk.verify(page, against: ref, withoutText: paper))
        XCTAssertFalse(try PDFWordClipInk.verify(page, against: ref, withoutText: ref))
    }

    func testCancellationPropagates() async throws {
        let task = Task.detached {
            let doc = try Self.document("BT /F1 24 Tf 32 54 Td (I) Tj ET")
            defer { withExtendedLifetime(doc) {} }
            let page = try XCTUnwrap(doc.page(at: 0))
            let ref = try XCTUnwrap(page.pageRef)
            withUnsafeCurrentTask { $0?.cancel() }
            return try PDFWordClipInk.verify(page, against: ref, withoutText: ref)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}
#endif
