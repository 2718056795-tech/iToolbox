#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class PDFToolIntegrityTests: XCTestCase {
    private func export(_ data: Data, as name: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.data")
        attachment.name = "proof--" + name + "--"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func file(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle(for: PDFToolIntegrityTests.self).url(forResource: name, withExtension: "pdf"))
    }

    @MainActor
    private func finish(_ job: PDFToolSession) async throws {
        for _ in 0..<500 {
            if !job.busy { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(job.busy)
        XCTAssertNil(job.issue)
    }

    @MainActor
    func testBothSidesSurviveSwiftUIClosingPickerBeforeCallback() async throws {
        let job = PDFToolSession()
        for side in [PDFToolSession.Slot.first, .second] {
            let url = try file(side == .first ? "amount-before" : "amount-after")
            job.pick(side, via: side == .first ? .files : .folder)
            XCTAssertEqual(job.route?.isFolder, side == .second)
            job.route = nil
            var loaded = false
            job.receive([.document(url, format: .pdf)]) { loaded = true }
            try await finish(job)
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
        export(Data(report.markdown.utf8), as: "changed.md")
        job.pick(.second)
        job.route = nil
        XCTAssertEqual(job.first?.url, left.url)
        XCTAssertEqual(job.second?.url, right.url)
        job.pick(.first)
        job.route = nil
        job.receive([.document(try file("amount-after"), format: .pdf)])
        try await finish(job)
        XCTAssertEqual(job.first?.name, "amount-after.pdf")
        XCTAssertNotEqual(job.first?.url, left.url)
        XCTAssertEqual(job.second?.url, right.url)
    }

    @MainActor
    private func syntheticPDF(in directory: URL) throws -> URL {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextAuthor as String: "ITB SYNTHETIC"]
        let bounds = CGRect(x: 0, y: 0, width: 360, height: 480)
        let source = directory.appending(path: "original.pdf")
        try UIGraphicsPDFRenderer(bounds: bounds, format: format).writePDF(to: source) { renderer in
            for text in ["ALPHA", "BRAVO", "DELTA"] {
                renderer.beginPage()
                (text as NSString).draw(at: CGPoint(x: 60, y: 90), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
        }
        return source
    }

    @MainActor
    private func finish(_ session: PDFSession) async throws {
        for _ in 0..<500 {
            if !session.busy { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.failure)
        XCTAssertNil(session.importIssue)
    }

    @MainActor
    func testUndoReleasesUnreachablePDFsButNotActiveHandoffs() async throws {
        let directory = try DocumentDisk.job()
        defer { DocumentDisk.clean(directory) }
        let source = try syntheticPDF(in: directory)
        let original = try Data(contentsOf: source)
        let session = PDFSession()
        let manager = FileManager.default
        func released(_ copy: URL) async throws {
            for _ in 0..<100 where manager.fileExists(atPath: copy.path) {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(manager.fileExists(atPath: copy.deletingLastPathComponent().path))
        }
        for index in 0..<24 {
            session.add([.picked(source, format: .pdf)])
            try await finish(session)
            let copy = try XCTUnwrap(session.book.pages.first?.file)
            XCTAssertNotEqual(copy, source)
            if index == 0 { session.prepare(.privacy) }
            session.edit { $0.undo() }
            XCTAssertTrue(session.book.pages.isEmpty)
            XCTAssertFalse(session.book.canUndo)
            if index == 0 {
                XCTAssertEqual(session.toolLaunch?.input.url, copy)
                XCTAssertEqual(try Data(contentsOf: copy), original)
                session.toolLaunch = nil
            }
            try await released(copy)
        }
        session.add([.picked(source, format: .pdf), .picked(source, format: .pdf)])
        try await finish(session)
        let first = try XCTUnwrap(session.book.pages.first?.file)
        let last = try XCTUnwrap(session.book.pages.last?.file)
        XCTAssertNotEqual(first, last)
        session.edit {
            try $0.select("1-3")
            $0.remove()
            $0.selectAll()
            for _ in 0..<19 { $0.rotate() }
        }
        XCTAssertEqual(try Data(contentsOf: first), original)
        session.edit { $0.rotate() }
        try await released(first)
        XCTAssertEqual(try Data(contentsOf: last), original)
        XCTAssertTrue(session.canInspectOriginal)
        session.reset()
        try await released(last)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    @MainActor
    func testSelectedOccurrencesReachNumberStampAndDiffInWorkspaceOrder() async throws {
        let directory = try DocumentDisk.job()
        defer { DocumentDisk.clean(directory) }
        let source = try syntheticPDF(in: directory)
        let original = try Data(contentsOf: source)
        let session = PDFSession()
        session.add([.picked(source, format: .pdf)])
        try await finish(session)
        session.edit {
            try $0.select("2")
            try $0.duplicate()
            $0.rotate()
            $0.reverse()
            try $0.select("2-4")
        }
        XCTAssertFalse(session.canInspectOriginal)
        session.prepare(.number)
        session.cancel()
        try await finish(session)
        XCTAssertNil(session.toolLaunch)
        for kind in [PDFToolLaunch.Kind.number, .stamp, .diff] {
            session.prepare(kind)
            try await finish(session)
            let launch = try XCTUnwrap(session.toolLaunch)
            XCTAssertEqual(launch.kind, kind)
            session.toolLaunch = nil
            let job = PDFToolSession(input: launch.input)
            let input = try XCTUnwrap(job.first)
            XCTAssertTrue(input.isSelection)
            XCTAssertEqual(input.pages, 3)
            XCTAssertNil(job.second)
            let doc = try XCTUnwrap(PDFDocument(url: input.url))
            XCTAssertEqual(doc.pageCount, 3)
            for (index, marker) in ["BRAVO", "BRAVO", "ALPHA"].enumerated() {
                let page = try XCTUnwrap(doc.page(at: index))
                XCTAssertEqual(page.rotation, index == 0 ? 90 : 0)
                XCTAssertTrue((page.string ?? "").filter { !$0.isWhitespace }.contains(marker))
            }

            if kind == .diff {
                session.reset()
                job.pick(.second, via: .folder)
                job.route = nil
                job.receive([.picked(source, format: .pdf)])
                try await finish(job)
                XCTAssertNil(job.issue)
                XCTAssertEqual(job.first?.url, input.url)
                let revision = try XCTUnwrap(job.second)
                let diff = try PDFDiff.compare(before: PDFDiffView.pages(in: input.url),
                                               after: PDFDiffView.pages(in: revision.url))
                XCTAssertTrue(diff.changedPages.contains(1))
                XCTAssertTrue(diff.changedPages.contains(3))
            } else {
                let output = try PDFToolFile.write("result.pdf", pages: input.pages) { url in
                    if kind == .number {
                        try PDFPageNumberFile.stamp(input.url, options: .init(), to: url)
                    } else {
                        var options = PDFStamp.Options()
                        options.text = "CHECK"
                        try PDFStampFile.stamp(input.url, options: options, to: url)
                    }
                }
                let result = try XCTUnwrap(PDFDocument(url: output.url))
                let rotated = try XCTUnwrap(result.page(at: 0))
                XCTAssertEqual(rotated.bounds(for: .mediaBox).size, CGSize(width: 480, height: 360))
                let last = try XCTUnwrap(result.page(at: 2)?.string).filter { !$0.isWhitespace }
                XCTAssertTrue(last.contains(kind == .number ? "3/3" : "CHECK"))
            }
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    @MainActor
    func testPrivacyRequiresOneIntactOriginalAndPreservesMetadataAndLifetime() async throws {
        let directory = try DocumentDisk.job()
        defer { DocumentDisk.clean(directory) }
        let source = try syntheticPDF(in: directory)
        let session = PDFSession()
        session.add([.picked(source, format: .pdf), .picked(source, format: .pdf)])
        try await finish(session)
        XCTAssertEqual(session.book.pages.count, 6)
        XCTAssertFalse(session.canInspectOriginal)
        session.edit { try $0.select("1-2") }
        session.prepare(.privacy)
        XCTAssertNotNil(session.failure)
        XCTAssertNil(session.toolLaunch)
        XCTAssertFalse(session.busy)
        session.edit { try $0.select("1-3") }
        XCTAssertTrue(session.canInspectOriginal)
        session.edit { $0.rotate() }
        XCTAssertFalse(session.canInspectOriginal)
        session.edit { $0.undo(); $0.reverse() }
        XCTAssertFalse(session.canInspectOriginal)
        session.edit { $0.undo() }
        XCTAssertTrue(session.canInspectOriginal)
        session.prepare(.privacy)
        XCTAssertNil(session.failure)
        XCTAssertEqual(session.toolLaunch?.kind, .privacy)
        let job = PDFToolSession(input: try XCTUnwrap(session.toolLaunch).input)
        XCTAssertEqual(job.first?.url, session.book.pages.first?.file)
        session.reset()
        let retained = try XCTUnwrap(job.first)
        XCTAssertFalse(retained.isSelection)
        XCTAssertEqual(try Data(contentsOf: retained.url), try Data(contentsOf: source))
        XCTAssertEqual(try PDFPrivacyFile.snapshot(at: retained.url).author, "ITB SYNTHETIC")
    }

    @MainActor
    func testPickingSameFileTwiceAndCancellingDoesNotInvalidateOtherSlot() async throws {
        let job = PDFToolSession()
        let source = try file("amount-before")
        var previous: URL?
        for _ in 0..<2 {
            job.pick(.first)
            job.route = nil
            job.receive([.picked(source, format: .pdf)])
            try await finish(job)
            let first = try XCTUnwrap(job.first)
            XCTAssertNotEqual(previous, first.url)
            previous = first.url
        }
        job.pick(.second)
        job.route = nil
        job.receive([.picked(source, format: .pdf)])
        job.cancel()
        XCTAssertFalse(job.busy)
        XCTAssertNil(job.second)
        XCTAssertEqual(job.first?.url, previous)
        job.receive([.picked(source, format: .pdf), .picked(source, format: .pdf)])
        XCTAssertNotNil(job.issue)
        XCTAssertNil(job.second)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(job.first).url), try Data(contentsOf: source))
        job.pick(.second, via: .folder)
        job.route = nil
        job.receive([.picked(try file("amount-after"), format: .pdf)])
        try await finish(job)
        XCTAssertEqual(job.second?.name, "amount-after.pdf")
        XCTAssertEqual(job.first?.url, previous)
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
        export(try Data(contentsOf: output), as: "no-annotations.pdf")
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
