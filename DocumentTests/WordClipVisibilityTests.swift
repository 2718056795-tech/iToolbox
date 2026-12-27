#if targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

final class WordClipVisibilityTests: XCTestCase {
    private let rule = "0 g 12 62 296 1 re f"
    private let label = "BT /F1 24 Tf 32 128 Td (VISIBLE) Tj ET"
    private let secret = "BT /F1 24 Tf 32 54 Td [(SEC) 0 (RET)] TJ ET"
    private let cell = "16 30 142 64 re W n"

    // Independent streams let the test vary the actual clip without changing
    // the original string, its position or the already painted horizontal rule.
    private func pdf(_ body: String, inner: String = "", bbox: String = "0 0 200 90") -> Data {
        func stream(_ content: String, _ attrs: String = "") -> String {
            "<< \(attrs) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let fonts = "/Font << /F1 4 0 R /F2 8 0 R /F3 10 0 R >>"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 180] /Resources << \(fonts) /XObject << /Outer 6 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            stream(body),
            stream("q /Inner Do Q", "/Type /XObject /Subtype /Form /Matrix [1 0 0 1 14 20] /BBox [0 0 280 130] /Resources << /XObject << /Inner 7 0 R >> >>"),
            stream(inner, "/Type /XObject /Subtype /Form /Matrix [1 0 0 1 10 12] /BBox [\(bbox)] /Resources << \(fonts) >>"),
            "<< /Type /Font /Subtype /Type0 /BaseFont /STSong-Light /Encoding /UniGB-UCS2-H /DescendantFonts [9 0 R] /ToUnicode 12 0 R >>",
            "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /STSong-Light /CIDSystemInfo << /Registry (Adobe) /Ordering (GB1) /Supplement 4 >> /FontDescriptor 13 0 R >>",
            "<< /Type /Font /Subtype /TrueType /BaseFont /ArialMT /Encoding /WinAnsiEncoding /FirstChar 65 /LastChar 90 /Widths [667 667 722 722 667 611 778 722 278 500 667 556 833 722 778 667 778 722 667 611 722 667 944 667 667 611] /FontDescriptor 11 0 R >>",
            "<< /Type /FontDescriptor /FontName /ArialMT /Flags 32 /FontBBox [-665 -325 2000 1040] /ItalicAngle 0 /Ascent 905 /Descent -212 /CapHeight 716 /StemV 80 >>",
            stream("""
            /CIDInit /ProcSet findresource begin 12 dict begin begincmap
            /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
            /CMapName /TestUnicode def /CMapType 2 def
            1 begincodespacerange <0000> <FFFF> endcodespacerange
            1 beginbfchar <4E2D> <4E2D> endbfchar
            endcmap CMapName currentdict /CMap defineresource pop end end
            """),
            "<< /Type /FontDescriptor /FontName /STSong-Light /Flags 6 /FontBBox [-25 -254 1000 880] /ItalicAngle 0 /Ascent 880 /Descent -120 /CapHeight 700 /StemV 80 >>"
        ]
        var data = "%PDF-1.5\n"
        var xref = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (i, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", data.utf8.count)
            data += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = data.utf8.count
        data += "\(xref)trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(data.utf8)
    }

    private func check(_ data: Data, _ expected: Bool, contains text: String = "SECRET",
                       line: UInt = #line) throws {
        let doc = try XCTUnwrap(PDFDocument(data: data))
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertTrue(page.string?.contains(text) == true, line: line)
        XCTAssertEqual(try PDFTextVisibility.useNativeText(page), expected, line: line)
        XCTAssertEqual(try PDFTextVisibility.useNativeText(page, checkingPaint: true), expected, line: line)
        XCTAssertEqual(try PDFTextVisibility.mayIndex(page), expected, line: line)
    }

    private func pixels(_ data: Data) throws -> Data {
        let doc = try XCTUnwrap(PDFDocument(data: data))
        defer { withExtendedLifetime(doc) {} }
        let ref = try XCTUnwrap(doc.page(at: 0)?.pageRef)
        let image = try XCTUnwrap(PDFRaster.recognition.render(ref))
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                                             bitsPerComponent: 8, bytesPerRow: image.width,
                                             space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(context.data), count: image.width * image.height)
    }

    private func mixed(_ file: URL) throws -> String {
        let product = try WordExport.convert([file], mode: .mixed, into: file.deletingLastPathComponent(),
                                             progress: Progress(totalUnitCount: 1))
        let bytes = try Data(contentsOf: XCTUnwrap(product.files.first))
        return String(decoding: try OfficeText.archiveMember(bytes, name: "word/document.xml"), as: UTF8.self)
    }

    func testRuleCannotAuthenticateInvisibleTextInWordTextOrSearch() throws {
        let base = "\(rule) \(label)"
        let hidden = pdf("\(base) q 0 62 320 1 re W n \(secret) Q")
        try check(hidden, false)
        XCTAssertEqual(try pixels(hidden), try pixels(pdf(base)))
        XCTAssertNotEqual(try pixels(hidden), try pixels(pdf("\(base) \(secret)")))
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = folder.appending(path: "rule.pdf")
        try hidden.write(to: source)
        let xml = try mixed(source)
        XCTAssertFalse(xml.contains("SECRET"))
        XCTAssertTrue(xml.contains("<pic:pic>"))
        let pages = try PDFProcessor.inspect(source, name: "rule")
        let output = try PDFProcessor.export(pages, as: .text, to: folder, progress: Progress(totalUnitCount: 1))
        let text = try String(contentsOf: XCTUnwrap(output.first), encoding: .utf8)
        XCTAssertFalse(text.localizedCaseInsensitiveContains("SECRET"))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("VISIBLE"))
    }

    func testPartialLastGlyphEmptyIntersectionAndColorControls() throws {
        let base = "\(rule) \(label)"
        try check(pdf("\(base) q 0 0 122 180 re W n \(secret) Q"), false)
        try check(pdf("\(base) q 0 96 320 84 re W n \(secret) Q"), false)
        try check(pdf("\(base) q 0 62 320 1 re W n 0 0 320 180 re W n \(secret) Q"), false)
        try check(pdf("1 g \(secret)"), false)
        try check(pdf("0 0 1 rg \(secret)"), true)
        try check(pdf("0 0 1 rg 12 24 280 72 re f \(secret)"), false)
        try check(pdf("\(base) \(secret)"), true)
        try check(pdf("q 0 62 320 1 re W n Q \(label) q \(cell) \(secret) Q"), true)
        let ordinary = pdf("q 0 0 320 180 re W n \(label) \(secret) Q")
        try check(ordinary, true)
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = folder.appending(path: "ordinary.pdf")
        try ordinary.write(to: source)
        let xml = try mixed(source)
        XCTAssertTrue(xml.contains("VISIBLE"))
        XCTAssertTrue(xml.contains("SECRET"))
    }

    func testNestedFormIntersectsParentAndLocalClipsWithTransformedBBox() throws {
        let inner = "BT /F1 24 Tf 8 22 Td (SECRET) Tj ET"
        let base = "\(rule) \(label)"
        try check(pdf("\(base) /Outer Do", inner: inner), true)
        try check(pdf("\(base) q 0 62 320 1 re W n /Outer Do Q", inner: inner), false)
        try check(pdf("\(base) /Outer Do", inner: "q 0 30 200 1 re W n \(inner) Q"), false)
        try check(pdf("\(base) /Outer Do", inner: inner, bbox: "0 30 200 31"), false)
        try check(pdf("\(base) q 1 0 0 2 0 2 cm 0 30 160 0.5 re W n 1 0 0 0.5 0 -1 cm \(secret) Q"), false)
    }

    func testOnlyAnUnchangedCellClipMayKeepUnknownFontCodesEditable() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let text = "BT /F2 24 Tf 32 54 Td <4E2D> Tj ET"
        let amount = "BT /F1 18 Tf 170 128 Td (17.25) Tj ET"
        let original = "\(rule) \(label) \(amount)"
        for (name, clip, accepted) in [("cell", cell, true), ("thin", "0 62 320 1 re W n", false),
                                        ("half", "0 30 45 70 re W n", false)] {
            let data = pdf("\(original) q \(clip) \(text) Q")
            let file = root.appending(path: name + ".pdf")
            try data.write(to: file)
            let document = try XCTUnwrap(PDFDocument(url: file))
            defer { withExtendedLifetime(document) {} }
            let page = try XCTUnwrap(document.page(at: 0))
            XCTAssertTrue(page.string?.contains("中") == true)
            // The strict scanner cannot map the CID font by ASCII byte.
            XCTAssertFalse(try PDFTextVisibility.useNativeText(page))
            XCTAssertFalse(try PDFTextVisibility.mayIndex(page))
            XCTAssertEqual(try PDFWordClipProof(source: file).isUnchanged(page), accepted, name)
            let xml = try mixed(file)
            XCTAssertEqual(xml.contains("中"), accepted, name)
            if accepted {
                XCTAssertTrue(xml.contains("17.25"))
                XCTAssertTrue(xml.contains("VISIBLE"))
            } else {
                XCTAssertTrue(xml.contains("<pic:pic>"))
            }
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
        // Only the three originals and three user outputs may exist.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(),
                       ["cell.docx", "cell.pdf", "half.docx", "half.pdf", "thin.docx", "thin.pdf"])
    }

    func testMixedFontsRequireEveryLocalCandidateToFit() throws {
        let heading = "q 0 0 320 180 re W n BT /F2 24 Tf 32 128 Td <4E2D> Tj ET Q"
        let text = "BT /F3 24 Tf 32 54 Td [(SEC) 0 (RET)] TJ ET"
        let good = pdf("\(heading) q \(cell) \(text) Q")
        XCTAssertTrue(try XCTUnwrap(PDFDocument(data: good)?.string).contains("中"))
        try check(good, true)
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = folder.appending(path: "mixed-fonts.pdf")
        try good.write(to: source)
        let xml = try mixed(source)
        XCTAssertTrue(xml.contains("中"))
        XCTAssertTrue(xml.contains("SECRET"))
        try check(pdf("\(rule) \(heading) q 0 62 320 1 re W n \(text) Q"), false)
        let duplicate = "BT /F3 24 Tf 172 54 Td (SECRET) Tj ET"
        // The first match is wholly inside. Only the last glyph of the
        // second match crosses the right edge, above the same black rule.
        let clipped = pdf("\(rule) \(heading) q 16 30 244 64 re W n \(text) \(duplicate) Q")
        XCTAssertEqual(try XCTUnwrap(PDFDocument(data: clipped)?.string).components(separatedBy: "SECRET").count, 3)
        try check(clipped, false)
        try check(pdf("\(heading) q 16 30 288 64 re W n \(text) \(duplicate) Q"), true)
        let accented = "BT /F1 24 Tf 32 54 Td <434146C9> Tj ET"
        try check(pdf("q 0 0 320 180 re W n \(accented) Q"), true, contains: "CAFÉ")
        try check(pdf("\(rule) q 0 62 320 1 re W n \(accented) Q"), false, contains: "CAFÉ")
    }
}
#endif
