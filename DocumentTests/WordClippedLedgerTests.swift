#if DEBUG && targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

/// Synthetic only. The artwork clip cuts out a coloured block far away from
/// every letter. Its removal changes page pixels but leaves all glyphs intact.
enum ClippedLedgerSample {
    static let amounts = ["48.27", "-63.80", "301.54", "915.08", "-24.97", "76.31", "520.46", "609.13"]

    static func make() -> Data {
        var drawing = """
        q 80 0 0 40 40 760 cm /Symbol Do Q
        q 32 230 112 55 re W n 1 0 0 rg 388 244 100 28 re f Q
        BT /F 20 Tf 140 773 Td (SAMPLE) Tj ET

        """
        for row in 0...amounts.count {
            let code = row == 0 ? "ID" : String(format: "%06d", row + 200)
            let amount = row == 0 ? "AMOUNT" : amounts[row - 1]
            let y = 682 - row * 38
            drawing += "BT /F 16 Tf 50 \(y) Td (\(code)) Tj ET\n"
            drawing += "BT /F 16 Tf 395 \(y) Td (\(amount)) Tj ET\n"
        }
        drawing += """
        q 32 230 112 55 re W n BT /CID 20 Tf 50 251 Td <0001> Tj ET Q
        BT /F 11 Tf 48 17 Td (ARCHIVE) Tj ET
        """
        return LedgerFixture.page(drawing, size: "595.28 841.89", cidObjects: CIDFontFixture.objects(first: 8))
    }
}

final class WordClippedLedgerTests: XCTestCase {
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
