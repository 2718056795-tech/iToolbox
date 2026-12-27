#if targetEnvironment(simulator)
import PDFKit
import XCTest
@testable import iToolbox

final class PDFToolIntegrityTests: XCTestCase {
    private func file(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle(for: PDFToolIntegrityTests.self).url(forResource: name, withExtension: "pdf"))
    }

    @MainActor
    func testBothSidesSurviveSwiftUIClosingPickerBeforeCallback() async throws {
        let job = PDFToolSession()
        for side in [PDFToolSession.Slot.first, .second] {
            let url = try file(side == .first ? "amount-before" : "amount-after")
            job.pick(side)
            job.presented = false
            var loaded = false
            job.selected(.success(url)) { loaded = true }
            for _ in 0..<500 {
                if !job.busy { break }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTAssertTrue(loaded, job.issue ?? "Picker dropped a file")
        }
        let left = try XCTUnwrap(job.first)
        let right = try XCTUnwrap(job.second)
        XCTAssertEqual(left.name, "amount-before.pdf")
        XCTAssertEqual(right.name, "amount-after.pdf")
        XCTAssertNotEqual(left.url.deletingLastPathComponent(), right.url.deletingLastPathComponent())
        let report = try PDFDiff.compare(before: PDFDiffView.pages(in: left.url), after: PDFDiffView.pages(in: right.url))
        XCTAssertEqual(report.changedPages, [1])
        XCTAssertTrue(report.markdown.contains("17.25"))
        XCTAssertTrue(report.markdown.contains("18.25"))
        job.pick(.second)
        job.presented = false
        XCTAssertEqual(job.first?.url, left.url)
        XCTAssertEqual(job.second?.url, right.url)
        job.pick(.first)
        job.presented = false
        job.selected(.success(try file("amount-after"))) {}
        for _ in 0..<500 {
            if !job.busy { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(job.first?.name, "amount-after.pdf")
        XCTAssertNotEqual(job.first?.url, left.url)
        XCTAssertEqual(job.second?.url, right.url)
    }

    func testOverlayNeverDropsLinksFormsOrAnnotations() throws {
        let input = try file("annotated")
        let original = try Data(contentsOf: input)
        let stage = try DocumentDisk.job()
        defer { DocumentDisk.clean(stage) }
        let output = stage.appending(path: "copy.pdf")
        XCTAssertThrowsError(try PDFPageNumberFile.stamp(input, options: .init(), to: output))
        XCTAssertThrowsError(try PDFStampFile.stamp(input, options: .init(), to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let before = try PDFPrivacyFile.snapshot(at: input)
        XCTAssertGreaterThan(before.annotationCount, 0)
        XCTAssertGreaterThan(before.linkCount, 0)
        XCTAssertGreaterThan(before.formFieldCount, 0)
        _ = try PDFPrivacyFile.scrub(input, removeAnnotations: true, to: output)
        let after = try PDFPrivacyFile.snapshot(at: output)
        XCTAssertEqual(after.annotationCount + after.formFieldCount + after.linkCount, 0)
        XCTAssertEqual(after.author, "")
        let reopened = try XCTUnwrap(CGPDFDocument(output as CFURL))
        let catalog = try XCTUnwrap(reopened.catalog)
        var forms: CGPDFDictionaryRef?
        XCTAssertFalse(CGPDFDictionaryGetDictionary(catalog, "AcroForm", &forms))
        XCTAssertEqual(try Data(contentsOf: input), original)
        XCTAssertThrowsError(try PDFPrivacyFile.scrub(input, removeAnnotations: true, to: input))
    }

    func testNonDefaultPageStart() throws {
        let stage = try DocumentDisk.job()
        defer { DocumentDisk.clean(stage) }
        let input = try file("amount-before")
        let output = stage.appending(path: "copy.pdf")
        var options = PDFPageNumber.Options()
        options.start = 4
        try PDFPageNumberFile.stamp(input, options: options, to: output)
        let text = try XCTUnwrap(PDFDocument(url: output)?.string)
        XCTAssertTrue(text.filter { !$0.isWhitespace }.contains("4/4"))
        XCTAssertTrue(text.contains("17.25"))
    }

    func testVisibleArtworkOnly() throws {
        for name in ["crop-image", "logo-curves-no-text"] {
            let input = try file(name)
            let stage = try DocumentDisk.job()
            defer { DocumentDisk.clean(stage) }
            let product = try WordExport.convert([input], mode: .mixed, into: stage, progress: Progress(totalUnitCount: 1))
            let data = try Data(contentsOf: XCTUnwrap(product.files.first))
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.data")
            attachment.name = "proof--" + name + ".docx--"
            attachment.lifetime = .keepAlways
            add(attachment)
            let png = try OfficeText.archiveMember(data, name: "word/media/image1.png")
            XCTAssertFalse(png.isEmpty)
        }
    }
}
#endif
