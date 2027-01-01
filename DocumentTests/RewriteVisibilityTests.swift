#if targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

final class RewriteVisibilityTests: XCTestCase {
    private var progress: Progress { Progress(totalUnitCount: 1) }

    private func folder() throws -> URL {
        let url = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(url) }
        return url
    }

    // Keep the appearance stream independent of PDFKit's annotation writer.
    // Only the second page is covered. The graphics-only variant exercises size targeting.
    private func fixture(covered: Bool = true, text: Bool = true) throws -> URL {
        func stream(_ body: String, _ keys: String = "") -> String {
            "<< \(keys) /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream"
        }
        let content = text ? "BT /F1 16 Tf 40 155 Td (HIDDEN SAMPLE) Tj ET" : "0 g 40 155 35 8 re f"
        let kind = text ? "/Subtype /Link /Dest [3 0 R /Fit] /Border [0 0 0]" : "/Subtype /Stamp /F 4"
        let appearance = covered ? "/AP << /N 8 0 R >>" : ""
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] /MediaBox [0 0 300 400] >>",
            "<< /Type /Page /Parent 2 0 R /Resources << >> /Contents 9 0 R >>",
            "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 5 0 R >> >> /Contents 6 0 R /Annots [7 0 R] >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            stream(content),
            "<< /Type /Annot /P 4 0 R /Rect [30 140 250 185] \(kind) \(appearance) >>",
            stream("0 g 0 0 220 45 re f", "/Type /XObject /Subtype /Form /BBox [0 0 220 45] /Resources << >>"),
            stream("0 g 20 20 30 30 re f"),
        ]
        var pdf = "%PDF-1.7\n"
        var xref = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = pdf.utf8.count
        pdf += xref + "trailer\n<< /Root 1 0 R /Size \(objects.count + 1) >>\nstartxref\n\(offset)\n%%EOF\n"
        let url = try folder().appending(path: "source.pdf")
        try Data(pdf.utf8).write(to: url)
        return url
    }

    private func assertBlocked(_ pages: [PDFLeaf], _ mode: PDFOutput, at number: Int) throws {
        let output = try folder()
        XCTAssertThrowsError(try PDFProcessor.export(pages, as: mode, to: output, progress: progress)) { error in
            guard case PDFProcessor.Failure.covered(let page) = error else {
                return XCTFail("Unexpected error for \(mode): \(error)")
            }
            XCTAssertEqual(page, number)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    func testSecondPageStopsMergingSplittingAndEditedCompression() throws {
        let source = try fixture()
        let original = try Data(contentsOf: source)
        let pages = try PDFProcessor.inspect(source, name: "Covered")
        let plain = try PDFProcessor.inspect(fixture(covered: false), name: "Plain")
        XCTAssertEqual(pages.count, 2)
        let mixed = [plain[0], pages[1]]
        try assertBlocked(mixed, .combined, at: 2)
        try assertBlocked(mixed, .compressed, at: 2)
        try assertBlocked(pages, .split, at: 2)
        try assertBlocked([pages[1], pages[0]], .compressed, at: 1)
        try assertBlocked([pages[1]], .compressed, at: 1)
        try assertBlocked([pages[0], pages[1], pages[1]], .combined, at: 2)
        var rotated = pages
        rotated[0].rotation = 90
        try assertBlocked(rotated, .compressed, at: 2)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testWholeCompressionKeepsOriginalAndDownstreamProtection() async throws {
        for text in [true, false] {
            let source = try fixture(text: text)
            let original = try Data(contentsOf: source)
            let result = try await DocumentStep(tool: .compress, target: 1)
                .run([source], in: folder(), progress: progress)
            let copy = try XCTUnwrap(result.files.first)
            XCTAssertNotEqual(copy, source)
            XCTAssertEqual(try Data(contentsOf: copy), original)
            XCTAssertEqual(try Data(contentsOf: source), original)
            XCTAssertTrue(result.missed)
            let pages = try PDFProcessor.inspect(copy, name: "Copy")
            try assertBlocked(pages, .images, at: 2)
            try assertBlocked(pages, .combined, at: 2)
            let output = try folder()
            XCTAssertThrowsError(try PDFImageExport.run([copy], format: .jpg, in: output, progress: progress)) {
                XCTAssertTrue($0.localizedDescription.contains("2"))
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        }
    }

    func testCropAndRenderingCheckLaterPagesBeforeMutation() throws {
        let source = try fixture()
        let doc = try PDFProcessor.openForEditing(source)
        let first = try XCTUnwrap(doc.page(at: 0))
        let crop = first.bounds(for: .cropBox)
        let output = try folder().appending(path: "result.pdf")
        for tool in [DocumentTool.crop, .watermark, .sign] {
            let step = DocumentStep(tool: tool, text: "MARK")
            XCTAssertThrowsError(try PageEngine.modify(doc, step: step, to: output, progress: progress)) {
                XCTAssertTrue($0.localizedDescription.contains("2"))
            }
            XCTAssertEqual(first.bounds(for: .cropBox), crop)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
        XCTAssertThrowsError(try RedactionPlan(doc, text: "SAMPLE", progress: progress)) {
            XCTAssertTrue($0.localizedDescription.contains("2"))
        }
    }

    func testSafeSelectionAndPlainNavigationLinkCanBeRewritten() throws {
        let source = try fixture()
        let safe = try PDFProcessor.inspect(source, name: "Covered")[0]
        let plain = try PDFProcessor.inspect(fixture(covered: false), name: "Plain")
        for mode in [PDFOutput.combined, .compressed] {
            let files = try PDFProcessor.export([safe] + plain, as: mode, to: folder(), progress: progress)
            let doc = try PDFProcessor.openForCopying(XCTUnwrap(files.first))
            XCTAssertEqual(doc.pageCount, 3)
            XCTAssertTrue(doc.page(at: 2)?.string?.contains("SAMPLE") == true)
        }
    }
}
#endif
