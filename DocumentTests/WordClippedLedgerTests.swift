#if DEBUG && targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

/// Synthetic only. The artwork clip cuts out a coloured block far away from
/// every letter. Its removal changes page pixels but leaves all glyphs intact.
enum ClippedLedgerSample {
    static let amounts = ["48.27", "-63.80", "301.54", "915.08", "-24.97", "76.31", "520.46", "609.13"]

    static func make(unmappedDecimal: Bool = false) -> Data {
        var drawing = """
        q 80 0 0 40 40 760 cm /Symbol Do Q
        BT /F 20 Tf 140 773 Td (SAMPLE) Tj ET

        """
        if !unmappedDecimal {
            drawing += "q 32 230 112 55 re W n 1 0 0 rg 388 244 100 28 re f Q\n"
        }
        for row in 0...amounts.count {
            let code = row == 0 ? "ID" : String(format: "%06d", row + 200)
            let amount = row == 0 ? "AMOUNT" : amounts[row - 1]
            let y = 682 - row * 38
            drawing += "BT /F 16 Tf 50 \(y) Td (\(code)) Tj ET\n"
            let font = unmappedDecimal && row == 1 ? "CID" : "F"
            drawing += "BT /\(font) 16 Tf 395 \(y) Td (\(amount)) Tj ET\n"
        }
        if unmappedDecimal {
            // The Type 1 glyph still paints a period. Only its Unicode map
            // is uncertain. Do not silently create an amount 100 times larger.
            let map = """
            /CIDInit /ProcSet findresource begin
            12 dict begin
            begincmap
            /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
            /CMapName /ITBUncertain-UCS def
            /CMapType 2 def
            1 begincodespacerange
            <00> <FF>
            endcodespacerange
            1 beginbfchar
            <2E> <E000>
            endbfchar
            1 beginbfrange
            <30> <39> <0030>
            endbfrange
            endcmap
            CMapName currentdict /CMap defineresource pop
            end
            end
            """
            return LedgerFixture.page(drawing, size: "595.28 841.89", cidObjects: [
                "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding /ToUnicode 9 0 R >>",
                "<< /Length \(map.utf8.count) >>\nstream\n\(map)\nendstream"
            ])
        }
        drawing += """
        q 32 230 112 55 re W n BT /CID 20 Tf 50 251 Td <0001> Tj ET Q
        BT /F 11 Tf 48 17 Td (ARCHIVE) Tj ET
        """
        return LedgerFixture.page(drawing, size: "595.28 841.89", cidObjects: CIDFontFixture.objects(first: 8))
    }
}

final class WordClippedLedgerTests: XCTestCase {
    func testUnmappedDecimalPreservesPrintedInkAndOtherEditableAmounts() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let input = root.appending(path: "unmapped-ledger.pdf")
        let bytes = ClippedLedgerSample.make(unmappedDecimal: true)
        try bytes.write(to: input)
        let original = try XCTUnwrap(PDFDocument(data: bytes))
        let page = try XCTUnwrap(original.page(at: 0))
        let text = try XCTUnwrap(page.string)
        let result = try WordExport.convert([input], mode: .mixed, into: root, progress: Progress(totalUnitCount: 1))
        let output = try XCTUnwrap(result.files.first)
        let word = try Data(contentsOf: output)
        for file in [input, output] {
            let attachment = XCTAttachment(data: try Data(contentsOf: file), uniformTypeIdentifier: "public.data")
            attachment.name = "proof--\(file.lastPathComponent)--"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let xml = String(decoding: try OfficeText.archiveMember(word, name: "word/document.xml"), as: UTF8.self)
        XCTAssertTrue(xml.contains("<w:tbl>"))
        XCTAssertTrue(xml.contains("<pic:pic>"))
        for token in ["SAMPLE", "000201", "000208"] + Array(ClippedLedgerSample.amounts.dropFirst()) {
            XCTAssertEqual(xml.components(separatedBy: token).count, 2, token)
        }
        for unsafe in ["4827", "48", "27", "48\u{e000}27"] {
            XCTAssertFalse(xml.contains(">\(unsafe)</w:t>"), unsafe)
        }
        // Some readers ignore ToUnicode and decode standard Helvetica on
        // their own. In that case only the original complete value is safe.
        if text.contains("48.27") {
            XCTAssertTrue(xml.contains(">48.27</w:t>"))
        } else {
            XCTAssertFalse(xml.contains("48.27</w:t>"))
            if text.contains("\u{e000}") {
                let notice = try XCTUnwrap(result.notice)
                XCTAssertTrue(notice.contains(tr("无法解码", "could not be decoded")))
            }
        }
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    func testFractionalA4WithLogoClippedCIDAndEightEditableAmounts() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let input = root.appending(path: "clipped-ledger.pdf")
        let bytes = ClippedLedgerSample.make()
        try bytes.write(to: input)
        let document = try XCTUnwrap(PDFDocument(url: input))
        defer { withExtendedLifetime(document) {} }
        let page = try XCTUnwrap(document.page(at: 0))
        XCTAssertFalse(try PDFTextVisibility.useNativeText(page))
        XCTAssertFalse(try PDFWordClipProof(source: input).isUnchanged(page))
        let result = try WordExport.convert([input], mode: .mixed, into: root, progress: Progress(totalUnitCount: 1))
        let output = try XCTUnwrap(result.files.first)
        let word = try Data(contentsOf: output)
        for file in [input, output] {
            let attachment = XCTAttachment(data: try Data(contentsOf: file), uniformTypeIdentifier: "public.data")
            attachment.name = "proof--\(file.lastPathComponent)--"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let xml = String(decoding: try OfficeText.archiveMember(word, name: "word/document.xml"), as: UTF8.self)
        for token in ["SAMPLE", "中", "000201", "000208"] + ClippedLedgerSample.amounts {
            XCTAssertEqual(xml.components(separatedBy: token).count, 2, token)
        }
        XCTAssertTrue(xml.contains("<w:tbl>"))
        XCTAssertTrue(xml.contains("<pic:pic>"))
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }
}
#endif
