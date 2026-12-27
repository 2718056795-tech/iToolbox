#if targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

final class WordBandTests: XCTestCase {
    func testInsetHeaderKeepsEditableCellsAndDoesNotShadeTheGrid() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let source = root.appending(path: "bands.pdf")
        let bytes = BandFixture.make()
        try bytes.write(to: source)
        let pdf = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual(pdf.pageCount, 1)
        let page = try XCTUnwrap(pdf.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox), CGRect(x: 0, y: 0, width: 595, height: 842))

        let result = try WordExport.convert([source], mode: .mixed, into: root, progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(result.files.count, 1)
        let data = try Data(contentsOf: XCTUnwrap(result.files.first))
        for (name, payload) in [("bands.pdf", bytes), ("bands.docx", data)] {
            let proof = XCTAttachment(data: payload, uniformTypeIdentifier: "public.data")
            proof.name = "proof--\(name)--"
            proof.lifetime = .keepAlways
            add(proof)
        }
        XCTAssertEqual(try Data(contentsOf: source), bytes)

        let xml = try OfficeText.archiveMember(data, name: "word/document.xml")
        let parser = XMLParser(data: xml)
        let table = BandTable()
        parser.delegate = table
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? "Invalid document XML")
        XCTAssertEqual(table.count, 1)
        XCTAssertEqual(table.grid.count, 2)
        XCTAssertTrue(table.grid.allSatisfy { $0 > 0 })
        XCTAssertEqual(table.grid.reduce(0, +), 595 * 20)
        XCTAssertEqual(table.rows, BandFixture.rows)
        XCTAssertEqual(table.whiteLabels, ["ITEM", "TOTAL"])
        // Both cells touch a page edge. The header row also includes the
        // gap before B201. Only text runs may have a backing in this table.
        XCTAssertTrue(table.oversizedFills.isEmpty, "Unexpected shading in \(table.oversizedFills)")

        // Dropping all blue paint would also leave the margins white.
        // Require the original rectangle behind the editable table, in EMUs.
        let body = String(decoding: xml, as: UTF8.self)
        let anchors = body.components(separatedBy: "<wp:anchor ").dropFirst().map {
            $0.components(separatedBy: "</wp:anchor>")[0]
        }
        let shapes = anchors.filter { $0.contains("<wps:wsp>") }
        XCTAssertEqual(shapes.count, 2)
        let band = try XCTUnwrap(shapes.first { $0.contains(#"<a:srgbClr val="003366"/>"#) })
        XCTAssertTrue(band.contains(#"behindDoc="1""#))
        XCTAssertTrue(band.contains(#"<a:srgbClr val="003366"/>"#))
        XCTAssertTrue(band.contains("<wp:positionH relativeFrom=\"page\"><wp:posOffset>\(48 * 12_700)</wp:posOffset>"))
        XCTAssertTrue(band.contains("<wp:positionV relativeFrom=\"page\"><wp:posOffset>\(160 * 12_700)</wp:posOffset>"))
        XCTAssertTrue(band.contains("<wp:extent cx=\"\(499 * 12_700)\" cy=\"\(32 * 12_700)\"/>"))
        let footer = String(decoding: try OfficeText.archiveMember(data, name: "word/footer1.xml"), as: UTF8.self)
        XCTAssertTrue(footer.contains("FORM"))
        XCTAssertTrue(footer.contains(#"<w:color w:val="FFFFFF"/>"#))
    }
}

/// Read native cell text only. A picture or text copied outside the table
/// cannot satisfy the row and column checks.
private final class BandTable: NSObject, XMLParserDelegate {
    var count = 0
    var grid = [Int]()
    var rows = [[String]]()
    var whiteLabels = [String]()
    var oversizedFills = [String]()
    private var stack = [String]()
    private var row = [String]()
    private var cell = ""
    private var white = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String]) {
        defer { stack.append(name) }
        if name == "w:tbl" { count += 1 }
        guard stack.contains("w:tbl") else { return }
        switch name {
        case "w:gridCol": grid.append(Int(attributes["w:w"] ?? "") ?? 0)
        case "w:tr": row = []
        case "w:tc": cell = ""; white = false
        case "w:color": white = attributes["w:val"] == "FFFFFF"
        case "w:shd" where stack.last != "w:rPr":
            oversizedFills.append(stack.last ?? name)
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if stack.last == "w:t", stack.contains("w:tc") { cell += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        defer { _ = stack.popLast() }
        if name == "w:tc" {
            row.append(cell)
            if white { whiteLabels.append(cell) }
        } else if name == "w:tr" { rows.append(row) }
    }
}
#endif

import Foundation

private enum BandFixture {
    static let rows = [["A101", "12.50"], ["A102", "34.75"], ["ITEM", "TOTAL"],
                       ["B201", "56.25"], ["B202", "78.90"]]

    static func make() -> Data {
        // Top-left coordinates: the blue band spans x 48...547, y 160...192.
        // At 18 pt the capitals of B201 start at y 216, leaving 24 pt clear.
        // Paint the backdrop first, then native text in reading order.
        var drawing = "q 0 0.2 0.4 rg 48 650 499 32 re f Q\n"
        drawing += "q 0 0 0 rg 48 4 499 28 re f Q\n"
        for (index, baseline) in [106, 138, 182, 229, 261].enumerated() {
            drawing += index == 2 ? "1 g\n" : "0 g\n"
            for (x, text) in zip([68, 410], rows[index]) {
                drawing += "BT /F 18 Tf \(x) \(842 - baseline) Td (\(text)) Tj ET\n"
            }
        }
        drawing += "1 g BT /F 12 Tf 68 13 Td (FORM 08) Tj ET\n"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F 4 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Length \(drawing.utf8.count) >>\nstream\n\(drawing)endstream"
        ]
        var pdf = "%PDF-1.5\n"
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = pdf.utf8.count
        pdf += table + "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(pdf.utf8)
    }
}
