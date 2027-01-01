#if targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

/// Synthetic pages only. A visible text layer must stay editable when a
/// rectangle clip or a subset font prevents the strict clip proof.
final class WordVisibleRecoveryTests: XCTestCase {
    func testClippedVisibleTextExportsAsWordTextRatherThanAPageImage() throws {
        let body = """
        q 0 0 320 180 re W n
        BT /F1 18 Tf 24 120 Td (VISIBLE) Tj ET
        BT /F1 14 Tf 24 80 Td (17.25) Tj ET
        Q
        """
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let file = folder.appending(path: "visible-clip.pdf")
        try pdf(body).write(to: file)
        let document = try XCTUnwrap(PDFDocument(url: file))
        let page = try XCTUnwrap(document.page(at: 0))
        XCTAssertTrue(page.string?.contains("VISIBLE") == true)
        let xml = try mixed(file)
        XCTAssertTrue(xml.contains("VISIBLE"))
        XCTAssertTrue(xml.contains("17.25"))
        XCTAssertTrue(xml.contains("<w:t"))
    }

    func testInsetPageClipStillExportsVisibleText() throws {
        let body = """
        q 0.01 0 320.38 180.2 re W n
        BT /F1 18 Tf 24 120 Td (VISIBLE) Tj ET
        BT /F1 14 Tf 24 80 Td (17.25) Tj ET
        Q
        """
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let file = folder.appending(path: "inset-clip.pdf")
        try pdf(body).write(to: file)
        let xml = try mixed(file)
        XCTAssertTrue(xml.contains("VISIBLE"))
        XCTAssertTrue(xml.contains("17.25"))
        XCTAssertTrue(xml.contains("<w:t"))
    }

    func testInvisibleRenderingModeStillKeepsThePageImage() throws {
        let body = "BT /F1 18 Tf 3 Tr 24 120 Td (SECRET) Tj ET"
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let file = folder.appending(path: "hidden.pdf")
        try pdf(body).write(to: file)
        let xml = try mixed(file)
        XCTAssertFalse(xml.contains("SECRET"))
        XCTAssertTrue(xml.contains("<pic:pic>"))
    }

    private func mixed(_ file: URL) throws -> String {
        let product = try WordExport.convert([file], mode: .mixed, into: file.deletingLastPathComponent(),
                                             progress: Progress(totalUnitCount: 1))
        let bytes = try Data(contentsOf: XCTUnwrap(product.files.first))
        return String(decoding: try OfficeText.archiveMember(bytes, name: "word/document.xml"), as: UTF8.self)
    }

    private func pdf(_ body: String) -> Data {
        func object(_ content: String) -> String {
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let cmap = """
        /CIDInit /ProcSet findresource begin 12 dict begin begincmap
        /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
        /CMapName /Test def /CMapType 2 def
        1 begincodespacerange <00> <FF> endcodespacerange
        endcmap CMapName currentdict /CMap defineresource pop end end
        """
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320.4 180.2] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding /ToUnicode 6 0 R >>",
            object(body),
            object(cmap)
        ]
        var data = "%PDF-1.4\n"
        var xref = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (i, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", data.utf8.count)
            data += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = data.utf8.count
        data += "\(xref)trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(data.utf8)
    }
}
#endif
