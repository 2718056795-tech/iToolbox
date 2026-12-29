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
        let fonts = "/Font << /F1 4 0 R /F2 10 0 R /F3 8 0 R >>"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 180] /Resources << \(fonts) /XObject << /Outer 6 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            stream(body),
            stream("q /Inner Do Q", "/Type /XObject /Subtype /Form /Matrix [1 0 0 1 14 20] /BBox [0 0 280 130] /Resources << /XObject << /Inner 7 0 R >> >>"),
            stream(inner, "/Type /XObject /Subtype /Form /Matrix [1 0 0 1 10 12] /BBox [\(bbox)] /Resources << \(fonts) >>"),
            "<< /Type /Font /Subtype /TrueType /BaseFont /ArialMT /Encoding /WinAnsiEncoding /FirstChar 65 /LastChar 90 /Widths [667 667 722 722 667 611 778 722 278 500 667 556 833 722 778 667 778 722 667 611 722 667 944 667 667 611] /FontDescriptor 9 0 R >>",
            "<< /Type /FontDescriptor /FontName /ArialMT /Flags 32 /FontBBox [-665 -325 2000 1040] /ItalicAngle 0 /Ascent 905 /Descent -212 /CapHeight 716 /StemV 80 >>",
        ] + CIDFontFixture.objects(first: 10)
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
        let text = "BT /F2 24 Tf 32 54 Td <0001> Tj ET"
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
            // Attach only this synthetic source and the actual product. The
            // internal comparison streams must stay in memory.
            for url in [file, root.appending(path: name + ".docx")] {
                let attachment = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "public.data")
                attachment.name = "proof--clip-\(url.lastPathComponent)--"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        // Only the three originals and three user outputs may exist.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(),
                       ["cell.docx", "cell.pdf", "half.docx", "half.pdf", "thin.docx", "thin.pdf"])
    }

    func testClippedDecorationOutsideGlyphsPreservesEditableTextWithoutRestoringClippedInk() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        // The unbounded control draws an additional rectangle far to the right.
        // Neither the top line nor the CID cell has a glyph reflected across
        // the page centre, so intersecting Word boxes with PDF boxes fails.
        let heading = "BT /F1 18 Tf 174 136 Td (-17.25) Tj ET"
        let lower = "BT /F2 24 Tf 32 54 Td <0001> Tj ET"
        for (name, clip, allowed) in [("decorated", cell, true), ("trimmed", "16 30 29 64 re W n", false)] {
            let file = root.appending(path: name + ".pdf")
            let data = pdf("\(heading) q \(clip) 264 42 28 15 re f \(lower) Q")
            try data.write(to: file)
            let document = try XCTUnwrap(PDFDocument(url: file))
            defer { withExtendedLifetime(document) {} }
            let page = try XCTUnwrap(document.page(at: 0))
            let proof = PDFWordClipProof(source: file)
            XCTAssertFalse(try PDFTextVisibility.useNativeText(page))
            XCTAssertFalse(try proof.isUnchanged(page))
            let words = try proof.visibleText(page, points: CGSize(width: 320, height: 180))
            XCTAssertEqual(!words.isEmpty, allowed, name)
            let xml = try mixed(file)
            XCTAssertEqual(xml.contains("中"), allowed, name)
            XCTAssertEqual(xml.contains("-17.25"), allowed, name)
            if !allowed { XCTAssertTrue(xml.contains("<pic:pic>")) }
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }

    func testMixedFontsRequireEveryLocalCandidateToFit() throws {
        let heading = "q 0 0 320 180 re W n BT /F2 24 Tf 32 128 Td <0001> Tj ET Q"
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

    func testClippedFauxBoldCJKExportsEditableWordAndRejectsSpoofedOutline() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        // Synthetic 8pt CJK glyph with a 0.22pt faux-bold contour stroke painted
        // directly over it inside a page that also carries a cell clip on a CID font.
        let glyph = "q 0 g 1 0 0 1 0 0 cm BT 8 0 0 8 36 56 Tm /F2 1 Tf <0001> Tj ET Q"
        let contour = "q 0.22 w 0 G 1 0 0 1 36 56 cm 0 0 m 7 0 7 7 7 7 c 0 7 0 0 0 0 c 1 3 6 3 6 4 c 3 1 4 6 4 6 c h S Q"
        let goodData = pdf("q \(cell) \(glyph) Q \(contour) \(label)")
        let goodFile = root.appending(path: "faux-bold.pdf")
        try goodData.write(to: goodFile)
        let goodDoc = try XCTUnwrap(PDFDocument(url: goodFile))
        defer { withExtendedLifetime(goodDoc) {} }
        let goodPage = try XCTUnwrap(goodDoc.page(at: 0))
        XCTAssertTrue(try PDFWordClipProof(source: goodFile).isUnchanged(goodPage))
        let goodXML = try mixed(goodFile)
        XCTAssertTrue(goodXML.contains("中"))
        XCTAssertTrue(goodXML.contains("VISIBLE"))

        // Spoofed white contour over black-on-black text must still be rejected.
        let spoof = """
        0 g 24 44 80 32 re f
        q 0 g 1 0 0 1 0 0 cm BT 8 0 0 8 36 56 Tm /F2 1 Tf <0001> Tj ET Q
        q 0.22 w 1 G 1 0 0 1 36 56 cm 0 0 m 7 0 7 7 7 7 c 0 7 0 0 0 0 c 1 3 6 3 6 4 c 3 1 4 6 4 6 c h S Q
        """
        let badData = pdf("q \(cell) \(spoof) Q \(label)")
        let badFile = root.appending(path: "spoof-outline.pdf")
        try badData.write(to: badFile)
        let badDoc = try XCTUnwrap(PDFDocument(url: badFile))
        defer { withExtendedLifetime(badDoc) {} }
        let badPage = try XCTUnwrap(badDoc.page(at: 0))
        XCTAssertFalse(try PDFWordClipProof(source: badFile).isUnchanged(badPage))
        XCTAssertFalse(try mixed(badFile).contains("中"))
    }

    func testRoundedCardAfterCJKTextAndRoundedIconClipExportsEditableWord() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let heading = "BT /F2 18 Tf 32 140 Td <0001> Tj ET"
        // Rounded icon mask (W* n) with no text inside, plus a clipped header divider.
        let headerRule = "q 24 162 272 10 re W n 0.6 g 16 164 280 2 re f Q"
        let iconMask = "q 240 120 m 276 120 l 280 120 280 156 276 156 c 240 156 l 236 156 236 120 240 120 c h W* n 0.2 0.5 0.9 rg 236 120 44 36 re f Q"
        // Rounded card drawn AFTER the CJK heading, enclosing later body text.
        let card = "0.95 g 20 24 m 292 24 l 300 24 300 84 292 84 c 20 84 l 12 84 12 24 20 24 c h f*"
        let cardText = "0.2 g BT /F2 16 Tf 32 54 Td <0001> Tj ET BT /F1 16 Tf 80 54 Td (17.25) Tj ET"

        let goodFile = root.appending(path: "receipt-card.pdf")
        try pdf("\(headerRule) q 12 12 296 156 re W n \(heading) \(iconMask) \(card) \(cardText) Q").write(to: goodFile)
        let goodXML = try mixed(goodFile)
        XCTAssertTrue(goodXML.contains("中"))
        XCTAssertTrue(goodXML.contains("17.25"))

        // Negative control: same rounded card painted OVER the body text must still fail.
        let coveredFile = root.appending(path: "receipt-covered.pdf")
        try pdf("\(headerRule) q 12 12 296 156 re W n \(heading) \(iconMask) \(cardText) \(card) Q").write(to: coveredFile)
        let coveredXML = try mixed(coveredFile)
        XCTAssertFalse(coveredXML.contains("17.25"))
        XCTAssertTrue(coveredXML.contains("<pic:pic>"))
    }

    func testTightCellClipSubPixelEdgeAndStackedVerticalOverlap() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        // Stacked bilingual rows: 9pt Helvetica (bottom ~102.1) above 12pt CID text
        // at y=93 (ascent box top 103.8 overlaps upper line-box by 1.7pt without colliding
        // physical ink), plus an ArialMT cell header clipped 0.08pt below cap height.
        let stacked = """
        q 0 0 320 180 re W n
        BT /F1 9 Tf 32 104 Td (TOTAL: 17.25) Tj ET
        BT /F2 12 Tf 32 93 Td <0001> Tj ET
        Q
        """
        // Cap top of ArialMT 10pt at y=50 is 50 + 7.16 = 57.16; clip top 57.08 shaves 0.08pt (0.32px at 4x).
        let tightCell = "q 24 36 120 21.08 re W n BT /F3 10 Tf 32 50 Td (TOTAL) Tj ET Q"
        let goodFile = root.appending(path: "tight-cell.pdf")
        try pdf("\(stacked) \(tightCell)").write(to: goodFile)
        let goodXML = try mixed(goodFile)
        XCTAssertTrue(goodXML.contains("TOTAL:"), "Stacked row label should stay editable")
        XCTAssertTrue(goodXML.contains("17.25"), "Stacked row amount should stay editable")
        XCTAssertTrue(goodXML.contains("中"), "Lower CID row should stay editable")

        // Clipping 3.5pt off the top of the ArialMT letters must still be rejected.
        let clippedCell = "q 24 36 120 17.66 re W n BT /F3 10 Tf 32 50 Td (TOTAL) Tj ET Q"
        let badFile = root.appending(path: "deep-clip.pdf")
        try pdf("\(stacked) \(clippedCell)").write(to: badFile)
        let badXML = try mixed(badFile)
        XCTAssertFalse(badXML.contains("17.25"))
        XCTAssertTrue(badXML.contains("<pic:pic>"))
    }
}
#endif
