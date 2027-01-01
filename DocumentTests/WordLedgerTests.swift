#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

/// One completely synthetic A4 page. The same bytes exercise PDFKit, the
/// mixed writer and the independent print/edit test on the Linux runner.
final class WordLedgerTests: XCTestCase {
    // The bilingual captions deliberately straddle the baseline of the
    // number in the other column. A page-wide grouping threshold used to
    // merge these three lines and shrink the text substantially.
    func testBilingualCaptionsAndJapaneseFooterSurvivePDFKitAndWord() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let source = root.appending(path: "captions.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let bytes = UIGraphicsPDFRenderer(bounds: bounds).pdfData { renderer in
            renderer.beginPage()
            func label(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, ink: UIColor = .black) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                    .font: UIFont.systemFont(ofSize: size), .foregroundColor: ink])
            }
            let c = renderer.cgContext
            c.setFillColor(UIColor(red: 0.09, green: 0.21, blue: 0.41, alpha: 1).cgColor)
            c.fill(CGRect(x: 38, y: 32, width: 519, height: 42))
            label("示例清单", x: 56, y: 43, size: 15, ink: .white)
            label("金额", x: 48, y: 100, size: 8)
            label("1,250.00", x: 498, y: 104, size: 10)
            label("Amount", x: 48, y: 111, size: 8)
            for (row, pair) in [("Item", "Total"), ("00125", "(17.25)"), ("00126", "8.90")].enumerated() {
                let y = CGFloat(150 + 26 * row)
                label(pair.0, x: 48, y: y, size: 11)
                label(pair.1, x: 498, y: y, size: 11)
            }
            label("請求書", x: 48, y: 816, size: 9)
        }
        try bytes.write(to: source)
        let result = try WordExport.convert([source], mode: .mixed, into: root, progress: Progress(totalUnitCount: 1))
        let data = try Data(contentsOf: XCTUnwrap(result.files.first))
        for (name, payload) in [("bilingual.pdf", bytes), ("bilingual.docx", data)] {
            let attachment = XCTAttachment(data: payload, uniformTypeIdentifier: "public.data")
            attachment.name = "proof--\(name)--"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let body = String(decoding: try OfficeText.archiveMember(data, name: "word/document.xml"), as: UTF8.self)
        XCTAssertTrue(body.contains("<w:tbl>"))
        for token in ["金额", "Amount", "1,250.00", "00125", "(17.25)", "00126", "8.90"] {
            XCTAssertEqual(body.components(separatedBy: token).count, 2, token)
        }
        XCTAssertFalse(body.contains("請求書"))
        let footer = String(decoding: try OfficeText.archiveMember(data, name: "word/footer1.xml"), as: UTF8.self)
        XCTAssertTrue(footer.contains("請求書"))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    #if DEBUG
    func testWordPreviewCanReopenWithoutTheSourcePDF() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let source = root.appending(path: "input.pdf")
        try LedgerFixture.make().write(to: source)
        let result = try WordExport.convert([source], mode: .mixed, into: root, progress: Progress(totalUnitCount: 1))
        let output = try XCTUnwrap(result.files.first)
        let original = try Data(contentsOf: output)
        try FileManager.default.removeItem(at: source)
        let proof = try WordProofRender(output)
        defer { withExtendedLifetime(proof) {} }
        let pdf = try XCTUnwrap(PDFDocument(url: proof.url))
        XCTAssertEqual(pdf.pageCount, 1)
        let page = try XCTUnwrap(pdf.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).size, CGSize(width: 595, height: 842))
        let text = try XCTUnwrap(page.string)
        for marker in ["SAMPLE", "000123", "17.25", "135.60", "ARCHIVE"] {
            XCTAssertTrue(text.contains(marker), marker)
        }
        XCTAssertEqual(try Data(contentsOf: output), original)
    }

    func testEditableA4WithSoftMaskAmountsAndFooter() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let source = root.appending(path: "demo.pdf")
        let bytes = LedgerFixture.make()
        try bytes.write(to: source)
        let pdf = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual(pdf.pageCount, 1)
        let original = try XCTUnwrap(pdf.page(at: 0))
        XCTAssertEqual(original.bounds(for: .mediaBox).size, CGSize(width: 595, height: 842))
        let progress = Progress(totalUnitCount: 1)
        let result = try WordExport.convert([source], mode: .mixed, into: root, progress: progress)
        let file = try XCTUnwrap(result.files.first)
        let data = try Data(contentsOf: file)
        for (name, payload) in [("ledger.pdf", bytes), ("ledger.docx", data)] {
            let attachment = XCTAttachment(data: payload, uniformTypeIdentifier: "public.data")
            attachment.name = "proof--\(name)--"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        let body = String(decoding: try OfficeText.archiveMember(data, name: "word/document.xml"), as: UTF8.self)
        XCTAssertTrue(body.contains("<w:tbl>"))
        XCTAssertTrue(body.contains("<pic:pic>"))
        XCTAssertFalse(body.contains("ARCHIVE"))
        for term in ["SAMPLE", "000123", "000124", "-17.25", "135.60"] {
            XCTAssertEqual(body.components(separatedBy: term).count, 2, term)
        }
        let footer = String(decoding: try OfficeText.archiveMember(data, name: "word/footer1.xml"), as: UTF8.self)
        XCTAssertEqual(footer.components(separatedBy: "ARCHIVE").count, 2)
    }
    #endif
}
#endif
