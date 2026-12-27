#if targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

final class WordBlendTests: XCTestCase {
    private let body = "BT /F1 24 Tf 32 128 Td (VISIBLE) Tj ET BT /F1 18 Tf 170 128 Td (17.25) Tj ET"
    private let glyph = "BT /F2 24 Tf 32 54 Td <4E2D> Tj ET"
    private let cell = "16 30 64 64 re W n"
    private let line = "1 g 0 0 320 180 re f 0 g 12 62 296 1 re f"
    // The small white mark sits in the left counter of 中. It supplies
    // contrast inside the glyph box but does not come from the text.
    private let dark = "0 g 16 30 64 64 re f 1 g 38 63 3 2 re f 0 g"

    private func pdf(_ commands: String, blend: String = "/Normal") -> Data {
        func stream(_ text: String) -> String {
            "<< /Length \(text.utf8.count) >>\nstream\n\(text)\nendstream"
        }
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 180] /Resources << /Font << /F1 4 0 R /F2 6 0 R >> /ExtGState << /Blend 10 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            stream(commands),
            "<< /Type /Font /Subtype /Type0 /BaseFont /STSong-Light /Encoding /UniGB-UCS2-H /DescendantFonts [7 0 R] /ToUnicode 8 0 R >>",
            "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /STSong-Light /CIDSystemInfo << /Registry (Adobe) /Ordering (GB1) /Supplement 4 >> /FontDescriptor 9 0 R >>",
            stream("""
            /CIDInit /ProcSet findresource begin 12 dict begin begincmap
            /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
            /CMapName /TestUnicode def /CMapType 2 def
            1 begincodespacerange <0000> <FFFF> endcodespacerange
            1 beginbfchar <4E2D> <4E2D> endbfchar
            endcmap CMapName currentdict /CMap defineresource pop end end
            """),
            "<< /Type /FontDescriptor /FontName /STSong-Light /Flags 6 /FontBBox [-25 -254 1000 880] /ItalicAngle 0 /Ascent 880 /Descent -120 /CapHeight 700 /StemV 80 >>",
            "<< /Type /ExtGState /BM \(blend) >>"
        ]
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
                             expectsClipProof: Bool) throws {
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
        for token in ["VISIBLE", "17.25", "中"] { XCTAssertTrue(text.contains(token), token) }
        XCTAssertFalse(try PDFTextVisibility.mayIndex(page))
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
            XCTAssertTrue(try exportedXML(control).contains("中"))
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
