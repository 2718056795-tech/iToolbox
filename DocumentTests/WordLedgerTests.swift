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
}
#endif

import Foundation

private enum LedgerFixture {
    static func make() -> Data {
        func stream(_ content: String, _ options: String = "") -> String {
            "<< \(options) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let image = "/Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8 /Filter /ASCIIHexDecode"
        var drawing = "q 80 0 0 40 40 760 cm /Symbol Do Q\n"
        func label(_ word: String, at x: Int, _ y: Int, size: Int = 16) {
            drawing += "BT /F \(size) Tf \(x) \(y) Td (\(word)) Tj ET\n"
        }
        label("SAMPLE", at: 140, 773, size: 20)
        for (row, pair) in [("ID", "AMOUNT"), ("000123", "-17.25"), ("000124", "135.60")].enumerated() {
            label(pair.0, at: 50, 682 - 32 * row)
            label(pair.1, at: 395, 682 - 32 * row)
        }
        label("ARCHIVE", at: 48, 17, size: 11)
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F 4 0 R >> /XObject << /Symbol 6 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            stream(drawing),
            stream("DC10300650CC>", image + " /ColorSpace /DeviceRGB /SMask 7 0 R"),
            stream("80FF>", image + " /ColorSpace /DeviceGray")
        ]
        var value = "%PDF-1.5\n"
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", value.utf8.count)
            value += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = value.utf8.count
        value += table + "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(value.utf8)
    }
}
