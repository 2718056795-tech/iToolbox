#if targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

final class WordAmountSignTests: XCTestCase {
    func testGraphicsInsideAmountsNeverSilentlyBecomePositiveText() throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let source = root.appending(path: "signs.pdf")
        let bytes = SignFixture.make()
        try bytes.write(to: source)
        let result = try WordExport.convert([source], mode: .mixed, into: root, progress: Progress(totalUnitCount: 1))
        let data = try Data(contentsOf: XCTUnwrap(result.files.first))
        for (name, payload) in [("signs.pdf", bytes), ("signs.docx", data)] {
            let proof = XCTAttachment(data: payload, uniformTypeIdentifier: "public.data")
            proof.name = "proof--\(name)--"
            proof.lifetime = .keepAlways
            add(proof)
        }
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        let xml = try OfficeText.archiveMember(data, name: "word/document.xml")
        let body = String(decoding: xml, as: UTF8.self)
        for name in ["Vector", "Bitmap", "Positive", "Negative", "21.75", "-43.62"] {
            XCTAssertTrue(body.contains(name), name)
        }
        XCTAssertTrue(body.contains("<a:blip "))
        XCTAssertFalse(body.contains("17.25"))
        XCTAssertFalse(body.contains("38.64"))
        let native = SignText()
        let parser = XMLParser(data: xml)
        parser.delegate = native
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? "Invalid DOCX")
        // Include every native run, so split digits, an added minus on the
        // positive control or a stray unsigned amount also fail the check.
        XCTAssertEqual(native.text.filter { !$0.isWhitespace },
                       "VectorBitmapPositiveUSD21.75NegativeUSD-43.62SingleCurrencyDollarFaded"
                       + "Columns12DrawnPlusExplicitUSD+76.10Plain71,234.56")
    }

    func testShortCurrencyGuttersAndDetachedSignWithoutFontAttributes() throws {
        let document = try XCTUnwrap(PDFDocument(data: SignFixture.make(closeFields: true)))
        let ref = try XCTUnwrap(document.page(at: 0)?.pageRef)
        let image = try XCTUnwrap(PDFRaster.png.render(ref, transparent: true))
        // Keep the 22 and 23 pt gutters deterministic across PDFKit versions.
        // With no attributed font PDFWordLines estimates 85% of box height.
        for ascent: CGFloat in [13, 14.4] {
            func run(_ text: String, _ x: CGFloat, _ baseline: CGFloat, _ width: CGFloat) -> WordLine {
                let rect = CGRect(x: x, y: baseline - ascent, width: width, height: 18)
                return WordLine(text: text, rect: rect, fontSize: rect.height * 0.85, bold: false, color: 0)
            }
            let lines = [
                run("Single", 60, 380, 50), run("3", 291, 380, 10),
                run("Currency", 60, 440, 73), run("USD", 240, 440, 38),
                run("49", 300, 440, 20), run(".", 320, 440, 5), run("81", 325, 440, 20),
                run("Dollar", 60, 500, 47), run("$", 267, 500, 10), run("57.06", 300, 500, 45),
                run("Columns", 60, 620, 71), run("12", 240, 620, 20),
                run("31", 300, 620, 20), run(".48", 321, 620, 24)
            ]
            let size = CGSize(width: 595, height: 842)
            let page = try PDFWordArtwork.compose(image, points: size, lines: lines)
            XCTAssertEqual(page.lines.map(\.text), ["Single", "Currency", "Dollar", "Columns", "12"])
            for point in [CGPoint(x: 285, y: 374), CGPoint(x: 281, y: 434),
                          CGPoint(x: 280, y: 494), CGPoint(x: 297, y: 614)] {
                XCTAssertTrue(page.graphics.contains { $0.rect.contains(point) }, "\(point)")
            }
        }
    }
}

private final class SignText: NSObject, XMLParserDelegate {
    var text = ""
    private var reading = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String]) {
        reading = name == "w:t"
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if reading { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        reading = false
    }
}
#endif

import Foundation

/// Only the controls have complete native amounts. The marks beneath the
/// digits are painted first so they cannot be mistaken for later redactions.
enum SignFixture {
    static func make() -> Data {
        make(closeFields: false)
    }

    static func make(closeFields: Bool) -> Data {
        // Page coordinates use baselines measured down from the top.
        var drawing = """
            0 g
            282 \(842 - 380 + 5) 7 1.6 re f
            277.8 \(842 - 440 + 5) \(closeFields ? 11 : 7) 1.6 re f
            q 7 0 0 1.6 276.5 \(842 - 500 + 5) cm /Mark Do Q
            q 0.588 0.588 0.588 rg 278.5 \(842 - 560 + 5) 7 1.6 re f Q
            272 \(842 - 620 - 5) 1 24 re f
            q 7 0 0 1.6 294 \(842 - 620 + 5) cm /Mark Do Q
            278.5 \(842 - 680 + 5) 7 1.6 re f
            281.2 164.3 1.6 7 re f

            """
        let entries = [("Vector", "17.25"), ("Bitmap", "38.64"), ("Positive", "21.75"), ("Negative", "-43.62")]
        for (i, pair) in entries.enumerated() {
            let y = 842 - (140 + 60 * i)
            drawing += "BT /F 18 Tf 60 \(y) Td (\(pair.0)) Tj ET\n"
            drawing += "BT /F 18 Tf 240 \(y) Td (USD  \(pair.1)) Tj ET\n"
            if i == 0 { drawing += "278.5 \(y + 5) 7 1.6 re f\n" }
            if i == 1 { drawing += "q 7 0 0 1.6 278.5 \(y + 5) cm /Mark Do Q\n" }
        }
        func row(_ label: String, _ baseline: Int, _ fields: [(Int, String)]) {
            for (x, text) in [(60, label)] + fields {
                drawing += "BT /F 18 Tf \(x) \(842 - baseline) Td (\(text)) Tj ET\n"
            }
        }
        row("Single", 380, [(closeFields ? 291 : 288, "3")])
        // Leave more than one Helvetica line height between independent
        // fields even if PDFKit inserts an unindexed break between them.
        row("Currency", 440, [(240, "USD"), (closeFields ? 300 : 304, "49.81")])
        row("Dollar", 500, [(267, "$"), (closeFields ? 300 : 303, "57.06")])
        row("Faded", 560, [(240, "USD  62.94")])
        row("Columns", 620, [(240, "12"), (300, "31.48")])
        row("DrawnPlus", 680, [(240, "USD  54.39")])
        row("Explicit", 740, [(240, "USD"), (304, "+76.10")])
        row("Plain", 788, [(240, "7"), (300, "1,234.56")])
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F 4 0 R >> /XObject << /Mark 6 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Length \(drawing.utf8.count) >>\nstream\n\(drawing)endstream",
            "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Length 1 >>\nstream\n\u{0}\nendstream"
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
