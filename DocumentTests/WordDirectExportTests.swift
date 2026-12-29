#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class WordDirectExportTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try DocumentDisk.job()
    }

    override func tearDownWithError() throws {
        if let root { DocumentDisk.clean(root) }
    }

    private func buildPDF(_ body: String, width: Int = 360, height: Int = 240,
                          annots: String = "", extraObjects: [String] = []) -> Data {
        func stream(_ content: String, _ attrs: String = "") -> String {
            "<< \(attrs) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let fonts = "/Font << /F1 4 0 R /F2 7 0 R >>"
        let extGState = "/ExtGState << /Off 6 0 R >>"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(width) \(height)] \(annots) /Resources << \(fonts) \(extGState) >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            stream(body),
            "<< /Type /ExtGState /ca 0 /CA 0 >>",
        ] + CIDFontFixture.objects(first: 7) + extraObjects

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

    private func convertDirect(_ name: String, data: Data) throws -> (product: DocumentProduct, xml: String) {
        let source = root.appending(path: name + ".pdf")
        try data.write(to: source)
        let product = try WordExport.convert([source], mode: .mixed, into: root,
                                             progress: Progress(totalUnitCount: 1),
                                             strictVisibility: false)
        let output = try XCTUnwrap(product.files.first)
        let bytes = try Data(contentsOf: output)
        let xml = String(decoding: try OfficeText.archiveMember(bytes, name: "word/document.xml"), as: UTF8.self)
        return (product, xml)
    }

    func testDirectExportPreservesBilingualTableRulesLogoAndFauxBold() throws {
        // Non-rectangular colored triangle logo, blue vector divider rule,
        // double-struck faux-bold header, tight cell clip on CID glyph, and amount columns.
        let body = """
        q 0.85 0.15 0.2 rg 24 196 m 56 196 l 40 224 l f Q
        q 0.1 0.35 0.85 rg 20 182 320 2 re f Q
        0 g
        BT /F1 16 Tf 72 204 Td (STATEMENT) Tj ET
        BT /F1 16 Tf 72.2 204 Td (STATEMENT) Tj ET
        q 20 120 130 34 re W n BT /F2 18 Tf 26 130 Td <0001> Tj ET Q
        BT /F1 13 Tf 168 132 Td (TOTAL:) Tj ET
        BT /F1 13 Tf 236 132 Td (17.25) Tj ET
        BT /F1 12 Tf 26 92 Td (ITEM-A) Tj ET
        BT /F1 12 Tf 236 92 Td (12.00) Tj ET
        BT /F1 12 Tf 26 68 Td (ITEM-B) Tj ET
        BT /F1 12 Tf 236 68 Td (5.25) Tj ET
        """
        let (product, xml) = try convertDirect("bilingual-direct", data: buildPDF(body))
        let regex = try NSRegularExpression(pattern: "<w:t[^>]*>([^<]*)</w:t>")
        let nsXML = xml as NSString
        let runs = regex.matches(in: xml, range: NSRange(location: 0, length: nsXML.length))
            .map { nsXML.substring(with: $0.range(at: 1)) }
        let joined = runs.joined(separator: " ")
        let compact = runs.joined()
        XCTAssertTrue(compact.contains("STATEMENT"),
                      "Missing header text; notice=\(product.notice ?? "nil") runs=\(runs)")
        XCTAssertTrue(joined.contains("中"), "Missing clipped CID glyph; runs=\(runs)")
        XCTAssertTrue(joined.contains("TOTAL:"), "Missing label text; runs=\(runs)")
        XCTAssertTrue(joined.contains("17.25"), "Missing amount text; runs=\(runs)")
        XCTAssertTrue(joined.contains("ITEM-A") && joined.contains("ITEM-B"), "runs=\(runs)")
        XCTAssertTrue(xml.contains("<pic:pic>"), "Non-rectangular colored logo should survive as PNG")
        XCTAssertTrue(xml.contains("wps:wsp") || xml.contains("a:prstGeom"),
                      "Blue horizontal rule should be preserved as DrawingML vector")
        let notice = try XCTUnwrap(product.notice)
        XCTAssertTrue(notice.contains("可编辑文字 1 页") || notice.contains("Pages with editable text: 1"), notice)
        XCTAssertTrue(notice.contains("整页图片 0 页") || notice.contains("Image-only pages: 0"), notice)
    }

    func testDirectExportHandlesRoundedCardEvenOddFillAndClippedIconMask() throws {
        // Reproduces browser/WebKit receipt geometry: header before an even-odd
        // rounded card fill (`f*`), an even-odd clipped icon (`W* n`), light-gray
        // secondary text, and blue link text.
        let body = """
        0 g
        BT /F1 18 Tf 24 204 Td (RECEIPT) Tj ET
        q 0.95 0.95 0.96 rg
        24 40 m 336 40 l 336 184 l 24 184 l h f*
        Q
        q
        36 124 m 72 124 l 72 160 l 36 160 l h W* n
        0.1 0.55 0.95 rg 36 124 36 36 re f
        1 1 1 rg 46 134 m 62 142 l 46 150 l f
        Q
        0.45 g
        BT /F1 11 Tf 86 144 Td (SUBSCRIPTION) Tj ET
        0 0.42 0.88 rg
        BT /F1 11 Tf 86 124 Td (MANAGE-PLAN) Tj ET
        0 g
        BT /F1 13 Tf 264 138 Td (28.00) Tj ET
        """
        let (product, xml) = try convertDirect("receipt-direct", data: buildPDF(body))
        XCTAssertTrue(xml.contains("RECEIPT"))
        XCTAssertTrue(xml.contains("SUBSCRIPTION"), "Light-gray label must remain editable")
        XCTAssertTrue(xml.contains("MANAGE-PLAN"), "Blue link text must remain editable")
        XCTAssertTrue(xml.contains("28.00"))
        XCTAssertTrue(xml.contains("<pic:pic>"), "Rounded clipped icon should be preserved as artwork")
        let notice = try XCTUnwrap(product.notice)
        XCTAssertTrue(notice.contains("整页图片 0 页") || notice.contains("Image-only pages: 0"), notice)
    }

    func testDirectExportFiltersInvisibleOnlyOCRLayerWithClearNotice() throws {
        for (name, hiddenStream) in [
            ("tr3-ocr", "0.2 0.3 0.7 rg 24 120 180 60 re f BT /F1 18 Tf 3 Tr 30 140 Td (SECRET) Tj ET"),
            ("zero-alpha-ocr", "0.2 0.3 0.7 rg 24 120 180 60 re f q /Off gs BT /F1 18 Tf 30 140 Td (HIDDEN) Tj ET Q")
        ] {
            let (product, xml) = try convertDirect(name, data: buildPDF(hiddenStream))
            XCTAssertFalse(xml.contains("SECRET"), name)
            XCTAssertFalse(xml.contains("HIDDEN"), name)
            XCTAssertTrue(xml.contains("<pic:pic>"), name)
            let notice = try XCTUnwrap(product.notice)
            XCTAssertTrue(notice.contains("整页图片 1 页") || notice.contains("Image-only pages: 1"), notice)
            XCTAssertTrue(notice.contains("不可见文字层") || notice.contains("Invisible text layer"), notice)
        }
    }

    func testDirectExportReportsNoTextLayerForPureImageScan() throws {
        let body = "0.2 0.2 0.2 rg 40 80 260 100 re f"
        let (product, xml) = try convertDirect("pure-scan", data: buildPDF(body))
        XCTAssertTrue(xml.contains("<pic:pic>"))
        let notice = try XCTUnwrap(product.notice)
        XCTAssertTrue(notice.contains("未检测到可选文字层") || notice.contains("No selectable text layer"), notice)
    }

    func testDirectExportAllowsAnnotationsWithNoticeWhileStrictStillRejects() throws {
        let annotIndex = 7 + CIDFontFixture.objects(first: 7).count
        let annotObject = "<< /Type /Annot /Subtype /Square /Rect [200 160 280 200] >>"
        let body = "0 g BT /F1 16 Tf 24 180 Td (ANNOTATED-PAGE) Tj ET"
        let data = buildPDF(body, annots: "/Annots [\(annotIndex) 0 R]", extraObjects: [annotObject])
        let source = root.appending(path: "annotated.pdf")
        try data.write(to: source)

        // Strict mode must continue rejecting pages with annotations.
        XCTAssertThrowsError(try WordExport.convert([source], mode: .mixed, into: root,
                                                    progress: Progress(totalUnitCount: 1),
                                                    strictVisibility: true))

        // Direct mode converts editable text and includes a verification notice.
        let product = try WordExport.convert([source], mode: .mixed, into: root,
                                             progress: Progress(totalUnitCount: 1),
                                             strictVisibility: false)
        let bytes = try Data(contentsOf: XCTUnwrap(product.files.first))
        let xml = String(decoding: try OfficeText.archiveMember(bytes, name: "word/document.xml"), as: UTF8.self)
        XCTAssertTrue(xml.contains("ANNOTATED-PAGE"))
        let notice = try XCTUnwrap(product.notice)
        XCTAssertTrue(notice.contains("批注或表单") || notice.contains("annotations or forms"), notice)
    }

    func testDocumentStepDefaultsStrictWordVisibilityOffAndDecodesLegacyPayload() throws {
        let step = DocumentStep(tool: .word)
        XCTAssertFalse(step.strictWordVisibility)

        let legacyJSON = Data(#"{"tool":"word","wordMode":"mixed"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(DocumentStep.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.wordMode, .mixed)
        XCTAssertFalse(decodedLegacy.strictWordVisibility)

        var strictStep = DocumentStep(tool: .word, wordMode: .mixed, strictWordVisibility: true)
        let encoded = try JSONEncoder().encode(strictStep)
        let roundTripped = try JSONDecoder().decode(DocumentStep.self, from: encoded)
        XCTAssertTrue(roundTripped.strictWordVisibility)
        strictStep.strictWordVisibility = false
        XCTAssertFalse(strictStep.strictWordVisibility)
    }
}
#endif
