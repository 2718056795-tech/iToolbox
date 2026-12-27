#if targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

final class WordBlendTests: XCTestCase {
    private let body = "BT /F1 24 Tf 32 128 Td (VISIBLE) Tj ET BT /F1 18 Tf 170 128 Td (17.25) Tj ET"
    private let glyph = "BT /F2 24 Tf 32 54 Td <0001> Tj ET"
    private let cell = "16 30 64 64 re W n"
    private let line = "1 g 0 0 320 180 re f 0 g 12 62 296 1 re f"
    // The small white mark sits in the left counter of 中. It supplies
    // contrast inside the glyph box but does not come from the text.
    private let dark = "0 g 16 30 64 64 re f 1 g 38 63 3 2 re f 0 g"

    private func pdf(_ commands: String, blend: String = "/Normal",
                     decoration: (resource: String, attributes: String, content: String)? = nil) -> Data {
        func stream(_ text: String, _ attributes: String = "") -> String {
            "<< \(attributes) /Length \(text.utf8.count) >>\nstream\n\(text)\nendstream"
        }
        let extra = decoration?.resource ?? ""
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 180] /Resources << /Font << /F1 4 0 R /F2 6 0 R >> /ExtGState << /Blend 11 0 R >> \(extra) >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            stream(commands),
        ] + CIDFontFixture.objects(first: 6) + [
            "<< /Type /ExtGState /BM \(blend) >>"
        ]
        if let decoration { objects.append(stream(decoration.content, decoration.attributes)) }
        var source = "%PDF-1.5\n"
        var xref = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (i, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", source.utf8.count)
            source += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = source.utf8.count
        source += "\(xref)trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(source.utf8)
    }

    private func pixels(_ data: Data, scale: Int) throws -> Data {
        let document = try XCTUnwrap(PDFDocument(data: data))
        defer { withExtendedLifetime(document) {} }
        let page = try XCTUnwrap(document.page(at: 0)?.pageRef)
        let width = 320 * scale, height = 180 * scale
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        defer { withExtendedLifetime(context) {} }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.drawPDFPage(page)
        return Data(bytes: try XCTUnwrap(context.data), count: width * height * 4)
    }

    private func exportedXML(_ file: URL) throws -> String {
        let product = try WordExport.convert([file], mode: .mixed, into: file.deletingLastPathComponent(),
                                             progress: Progress(totalUnitCount: 1))
        let bytes = try Data(contentsOf: XCTUnwrap(product.files.first))
        return String(decoding: try OfficeText.archiveMember(bytes, name: "word/document.xml"), as: UTF8.self)
    }

    private func checkHidden(_ source: Data, unclipped: Data, omitted: Data, visible: Data,
                             expectsClipProof: Bool, heading: [String] = ["VISIBLE", "17.25"],
                             symbol: String = "中") throws {
        for scale in [3, 4] {
            let original = try pixels(source, scale: scale)
            XCTAssertEqual(original, try pixels(unclipped, scale: scale))
            XCTAssertEqual(original, try pixels(omitted, scale: scale))
            XCTAssertNotEqual(original, try pixels(visible, scale: scale))
        }
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let file = folder.appending(path: "blend.pdf")
        try source.write(to: file)
        let document = try XCTUnwrap(PDFDocument(url: file))
        defer { withExtendedLifetime(document) {} }
        let page = try XCTUnwrap(document.page(at: 0))
        let text = try XCTUnwrap(page.string)
        for token in heading + [symbol] { XCTAssertTrue(text.contains(token), token) }
        XCTAssertFalse(try PDFTextVisibility.useNativeText(page))
        XCTAssertFalse(try PDFTextVisibility.mayIndex(page))
        XCTAssertFalse(try PDFTextVisibility.useNativeText(page, checkingPaint: true) {
            XCTFail("Text-only export must not rely on a Word-only proof")
            return true
        })
        var proofs = [Bool]()
        let clipProof = PDFWordClipProof(source: file)
        let native = try PDFTextVisibility.useNativeText(page) {
            let result = try clipProof.isUnchanged(page)
            proofs.append(result)
            return result
        }
        XCTAssertEqual(proofs, expectsClipProof ? [false] : [])
        XCTAssertFalse(native)
        let xml = try exportedXML(file)
        XCTAssertFalse(xml.contains("中"))
        XCTAssertFalse(xml.contains(">\(symbol)</w:t>"))
        XCTAssertFalse(xml.contains("VISIBLE"))
        XCTAssertTrue(xml.contains("<pic:pic>"))
        XCTAssertEqual(try Data(contentsOf: file), source)
        if expectsClipProof {
            // An unsupported file structure must not make the negative
            // assertion pass. Inverting only the glyph color must succeed.
            let control = folder.appending(path: "visible.pdf")
            try visible.write(to: control)
            let reference = try XCTUnwrap(PDFDocument(url: control))
            defer { withExtendedLifetime(reference) {} }
            let other = try XCTUnwrap(reference.page(at: 0))
            XCTAssertTrue(try PDFWordClipProof(source: control).isUnchanged(other))
            let result = try exportedXML(control)
            XCTAssertTrue(result.contains(symbol == "中" ? "中" : ">\(symbol)</w:t>"))
            for token in heading { XCTAssertTrue(result.contains(token), token) }
        }
    }

    func testLightenCannotBorrowContrastFromAnEarlierRule() throws {
        let prefix = "\(line) \(body) q /Blend gs"
        let stream = "\(prefix) 0 62 320 1 re W n \(glyph) Q"
        try checkHidden(pdf(stream, blend: "/Lighten"),
                        unclipped: pdf("\(prefix) \(glyph) Q", blend: "/Lighten"),
                        omitted: pdf("\(prefix) 0 62 320 1 re W n Q", blend: "/Lighten"),
                        visible: pdf("\(prefix) \(glyph) Q"), expectsClipProof: false)
    }

    func testBlackOnBlackCellNeedsIndependentGlyphContribution() throws {
        let prefix = "\(dark) \(body) q"
        try checkHidden(pdf("\(prefix) \(cell) \(glyph) Q"),
                        unclipped: pdf("\(prefix) \(glyph) Q"),
                        omitted: pdf("\(prefix) \(cell) Q"),
                        visible: pdf("\(prefix) \(cell) 1 g \(glyph) Q"), expectsClipProof: true)
    }

    func testFullPageClipCannotAuthenticateBlackGlyphWithWhiteCounter() throws {
        let prefix = "\(dark) \(body) q"
        let whole = "0 0 320 180 re W n"
        let source = pdf("\(prefix) \(whole) \(glyph) Q")
        try checkHidden(source, unclipped: pdf("\(prefix) \(glyph) Q"),
                        omitted: pdf("\(prefix) \(whole) Q"),
                        visible: pdf("\(prefix) \(whole) 1 g \(glyph) Q"), expectsClipProof: true)
        let document = try XCTUnwrap(PDFDocument(data: source))
        defer { withExtendedLifetime(document) {} }
        let page = try XCTUnwrap(document.page(at: 0))
        guard case let .text(read, recognized) = try PDFPageText.read(page) else {
            return XCTFail("The visible heading must survive text export")
        }
        XCTAssertTrue(recognized)
        XCTAssertTrue(read.localizedCaseInsensitiveContains("VISIBLE"))
        XCTAssertFalse(read.contains("中"))
    }

    func testOnlyGlyphInCellStillNeedsIndependentInk() throws {
        // No outer text to make the page-wide bounds exceed the cell.
        try checkHidden(pdf("\(dark) q \(cell) \(glyph) Q"),
                        unclipped: pdf("\(dark) q \(glyph) Q"),
                        omitted: pdf("\(dark) q \(cell) Q"),
                        visible: pdf("\(dark) q \(cell) 1 g \(glyph) Q"),
                        expectsClipProof: true, heading: [])
    }

    func testMappedASCIIInCellCannotBorrowWhiteMark() throws {
        // The only occurrence of O is wholly within its clip. Its counter
        // contains the white mark even when the letter is omitted.
        let letter = "BT /F1 24 Tf 32 54 Td (O) Tj ET"
        let prefix = "\(dark) \(body) q"
        try checkHidden(pdf("\(prefix) \(cell) \(letter) Q"),
                        unclipped: pdf("\(prefix) \(letter) Q"),
                        omitted: pdf("\(prefix) \(cell) Q"),
                        visible: pdf("\(prefix) \(cell) 1 g \(letter) Q"),
                        expectsClipProof: true, symbol: "O")
    }

    func testUnclippedDecoratedCellKeepsOnlyContributingTextEditable() throws {
        let prefix = "\(dark) \(body)"
        let source = pdf("\(prefix) \(glyph)")
        try checkHidden(source, unclipped: source, omitted: pdf(prefix),
                        visible: pdf("\(prefix) 1 g \(glyph)"), expectsClipProof: true)
    }

    func testUnclippedWhiteOnWhiteCannotBorrowBlackSpeck() throws {
        let prefix = "1 g 16 30 64 64 re f 0 g 38 63 3 2 re f \(body)"
        let source = pdf("\(prefix) 1 g \(glyph)")
        try checkHidden(source, unclipped: source, omitted: pdf(prefix),
                        visible: pdf("\(prefix) 0 g \(glyph)"), expectsClipProof: true)
    }

    func testPatternFilledPanelCannotImpersonateSolidPaper() throws {
        let pattern = ("/Pattern << /Panel 12 0 R >>",
                       "/Type /Pattern /PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 320 180] " +
                       "/XStep 320 /YStep 180 /Resources << >>", dark)
        let prefix = "q /Pattern cs /Panel scn 16 30 64 64 re f Q \(body)"
        let source = pdf("\(prefix) \(glyph)", decoration: pattern)
        try checkHidden(source, unclipped: source, omitted: pdf(prefix, decoration: pattern),
                        visible: pdf("\(prefix) 1 g \(glyph)", decoration: pattern), expectsClipProof: true)
    }

    func testUnclippedWhiteTextBesideImageRemainsEditable() throws {
        let image = ("/XObject << /Logo 12 0 R >>",
                     "/Type /XObject /Subtype /Image /Width 2 /Height 2 /BitsPerComponent 8 " +
                     "/ColorSpace /DeviceRGB /Filter /ASCIIHexDecode", "EA541284CE557335EF366ABB>")
        let prefix = "q 64 0 0 48 200 36 cm /Logo Do Q \(dark) \(body)"
        let commands = "\(prefix) 1 g \(glyph)"
        let source = pdf(commands, decoration: image)
        XCTAssertNotEqual(try pixels(source, scale: 3), try pixels(pdf(prefix, decoration: image), scale: 3))
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let file = folder.appending(path: "illustrated.pdf")
        try source.write(to: file)
        let xml = try exportedXML(file)
        for token in ["VISIBLE", "17.25", "中", "<pic:pic>"] { XCTAssertTrue(xml.contains(token), token) }
        XCTAssertEqual(try Data(contentsOf: file), source)
    }

    func testUniformBilingualBandsKeepNativeTextWithoutComparison() throws {
        let paper = "q 0.92 g 12 30 300 64 re f 0.88 0.94 1 rg 12 108 300 60 re f Q"
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        for (name, clip) in [("flat", ""), ("whole", "0 0 320 180 re W n")] {
            let file = folder.appending(path: name + ".pdf")
            let source = pdf("\(paper) q \(clip) \(body) \(glyph) Q")
            try source.write(to: file)
            let doc = try XCTUnwrap(PDFDocument(url: file))
            defer { withExtendedLifetime(doc) {} }
            let page = try XCTUnwrap(doc.page(at: 0))
            XCTAssertTrue(try PDFTextVisibility.useNativeText(page) {
                XCTFail("Uniform backgrounds do not need a second render")
                return false
            })
            XCTAssertTrue(try PDFTextVisibility.mayIndex(page))
            let xml = try exportedXML(file)
            for token in ["VISIBLE", "17.25", "中"] { XCTAssertTrue(xml.contains(token), token) }
            XCTAssertEqual(try Data(contentsOf: file), source)
        }
    }

    func testOnlyOrdinaryBlendChoicesPreserveNativeText() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let commands = "q /Blend gs \(body) Q"
        let ordinary = ["/Normal", "/Compatible", "[/Normal /Compatible]"]
        let unsafe = ["/Lighten", "/Multiply", "/Unknown", "[]", "[(Normal)]",
                      "[/Lighten /Normal]", "[/Normal /Lighten]", "[/Compatible /Darken]"]
        for (index, mode) in (ordinary + unsafe).enumerated() {
            let data = pdf(commands, blend: mode)
            let doc = try XCTUnwrap(PDFDocument(data: data))
            defer { withExtendedLifetime(doc) {} }
            let page = try XCTUnwrap(doc.page(at: 0))
            XCTAssertTrue(page.string?.contains("VISIBLE") == true, mode)
            let expected = ordinary.contains(mode)
            XCTAssertEqual(try PDFTextVisibility.useNativeText(page), expected, mode)
            XCTAssertEqual(try PDFTextVisibility.mayIndex(page), expected, mode)
            if expected {
                let file = folder.appending(path: "ordinary-\(index).pdf")
                try data.write(to: file)
                let xml = try exportedXML(file)
                XCTAssertTrue(xml.contains("VISIBLE"), mode)
                XCTAssertTrue(xml.contains("17.25"), mode)
            }
        }
    }
}
#endif
