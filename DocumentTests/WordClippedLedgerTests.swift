#if DEBUG && targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

/// Synthetic only. The artwork clip cuts out a coloured block far away from
/// every letter. Its removal changes page pixels but leaves all glyphs intact.
enum ClippedLedgerSample {
    static let amounts = ["48.27", "-63.80", "301.54", "915.08", "-24.97", "76.31", "520.46", "609.13"]

    enum Missing: Int {
        case decimal = 1, leadingDigit = 2
    }

    static func make(unmapped: Missing? = nil) -> Data {
        var drawing = """
        q 80 0 0 40 40 760 cm /Symbol Do Q
        BT /F 20 Tf 140 773 Td (SAMPLE) Tj ET

        """
        if unmapped == nil {
            drawing += "q 32 230 112 55 re W n 1 0 0 rg 388 244 100 28 re f Q\n"
        }
        for row in 0...amounts.count {
            let code = row == 0 ? "ID" : String(format: "%06d", row + 200)
            let amount = row == 0 ? "AMOUNT" : amounts[row - 1]
            let y = 682 - row * 38
            drawing += "BT /F 16 Tf 50 \(y) Td (\(code)) Tj ET\n"
            let font = unmapped?.rawValue == row ? "CID" : "F"
            drawing += "BT /\(font) 16 Tf 395 \(y) Td (\(amount)) Tj ET\n"
        }
        if let unmapped {
            // The printed glyphs don't change. Only the Unicode map for
            // the period in 48.27 or the leading 6 in -63.80 is uncertain.
            let target = unmapped == .decimal ? 0x2E : 0x36
            let mappings = "-.0123456789".utf8.map { byte in
                let code = Int(byte)
                return String(format: "<%02X> <%04X>", code, code == target ? 0xE000 : code)
            }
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
            \(mappings.count) beginbfchar
            \(mappings.joined(separator: "\n"))
            endbfchar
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
        try verifyMissing(.decimal, name: "unmapped-ledger", invalid: ["4827", "48", "27", "48\u{e000}27"])
    }

    func testUnmappedLeadingDigitPreservesSignAndOtherEditableAmounts() throws {
        try verifyMissing(.leadingDigit, name: "unmapped-negative", invalid: ["-", "3.80", "-3.80", "-\u{e000}3.80"])
    }

    private func verifyMissing(_ missing: ClippedLedgerSample.Missing, name: String, invalid: [String]) throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let input = root.appending(path: name + ".pdf")
        let bytes = ClippedLedgerSample.make(unmapped: missing)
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
        var amounts = ClippedLedgerSample.amounts
        let originalAmount = amounts.remove(at: missing.rawValue - 1)
        for token in ["SAMPLE", "000201", "000208"] + amounts {
            XCTAssertEqual(xml.components(separatedBy: token).count, 2, token)
        }
        for unsafe in invalid {
            XCTAssertFalse(xml.contains(">\(unsafe)</w:t>"), unsafe)
        }
        // Some readers ignore ToUnicode and decode standard Helvetica on
        // their own. In that case only the original complete value is safe.
        if text.contains(originalAmount) {
            XCTAssertTrue(xml.contains(">\(originalAmount)</w:t>"))
        } else {
            XCTAssertFalse(xml.contains(">\(originalAmount)</w:t>"))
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
