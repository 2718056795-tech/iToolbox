#if os(iOS) && canImport(iToolbox)
import PDFKit
import QuickLook
import UIKit
import XCTest
@testable import iToolbox

final class MediaHandoffTests: XCTestCase {
    func testNameChecksCountTheActualExtensionAndSequenceNumber() throws {
        let word = URL(fileURLWithPath: "/input.docx")
        let zip = URL(fileURLWithPath: "/output.zip")
        let base = String(repeating: "表", count: 70)
        XCTAssertEqual(try DocumentOutputName.base(base, files: [word, zip], start: 999), base)
        XCTAssertThrowsError(try DocumentOutputName.base(base, files: [zip, word], start: 999))
        XCTAssertThrowsError(try DocumentOutputName.base(base + "abcde.docx", files: [word]))
        XCTAssertThrowsError(try DocumentOutputName.base("file", files: [word], start: Int.max))
    }

    func testTwoLongImageNamesCanBeArrangedWithoutReplacingEitherFile() async throws {
        let stem = String(repeating: "表", count: 71) + "ab"
        let first = try image(in: directory(), name: stem + ".PNG", landscape: true)
        let last = try image(in: directory(), name: stem + ".PNG", landscape: false)
        let items = ImportItem.documents([first, last], format: .images)
        let files = try await MediaSources.documents(items, in: directory(), forArrangement: true)
        XCTAssertEqual(files.map(\.lastPathComponent), [stem + ".PNG", String(repeating: "表", count: 70) + " (2).PNG"])
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, try [first, last].map { try Data(contentsOf: $0) })
    }
    private func directory() throws -> URL {
        let folder = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(folder) }
        return folder
    }

    private func image(in folder: URL, name: String, landscape: Bool) throws -> URL {
        let size = landscape ? CGSize(width: 160, height: 90) : CGSize(width: 90, height: 160)
        let image = Imaging.canvas(size) { context in
            context.setFillColor((landscape ? UIColor.blue : UIColor.red).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
        }
        let url = folder.appendingPathComponent(name)
        try XCTUnwrap(image.pngData()).write(to: url)
        return url
    }

    @MainActor
    func testFilesToArrangedPDFReplacesQuickShareAfterPublish() async throws {
        let first = try image(in: directory(), name: "Invoice.PNG", landscape: false)
        let second = try image(in: directory(), name: "Invoice.PNG", landscape: true)
        let originals = try [first, second].map { try Data(contentsOf: $0) }
        let items = ImportItem.documents([first, second], format: .images)
        let media = MediaSession()
        media.perform(importing: true, clearOnImport: true) { folder, _ in
            try await MediaSources.documents(items, in: folder, forArrangement: true)
        }
        await media.work?.value
        XCTAssertNil(media.failure)
        let inputs = media.inputs
        XCTAssertEqual(inputs.map { $0.url.lastPathComponent }, ["Invoice.PNG", "Invoice (2).PNG"])
        media.perform(importing: false) { folder, _ in
            try await MediaProcessor.run(.toPDF, inputs, nil, "", folder)
        }
        await media.work?.value
        let quick = try XCTUnwrap(media.results.first)
        let editor = DocumentSession()
        defer { editor.finish() }
        editor.load(inputs.map(\.url))
        await editor.work?.value
        XCTAssertNil(editor.failure)
        XCTAssertEqual(editor.files.map(\.lastPathComponent), ["Invoice.PNG", "Invoice (2).PNG"])
        guard editor.files.count == 2 else { return XCTFail("Failed to hand off the original images") }
        editor.files.swapAt(0, 1)
        let step = DocumentStep(tool: .compose, paper: .fit, target: 200_000)
        editor.process { folder, progress in
            try await step.run(editor.files, in: folder, progress: progress)
        } ready: { _ in } interrupted: { _ in XCTFail("Unexpected interruption") }
        await editor.work?.value
        let product = try XCTUnwrap(editor.preview)
        XCTAssertEqual(product.target, 200_000)
        XCTAssertLessThanOrEqual(product.after, product.target)
        XCTAssertEqual(media.latestResultID, quick.id, "A preview alone must not discard a previous export")
        let repository = Repository(root: try directory())
        let name = try DocumentOutputName.base("  Reordered.PDF ", files: product.files)
        let record = try await repository.publish(product.files, name: name, operation: step.tool.rawValue)
        await media.acceptLayout(record)
        XCTAssertEqual(record.names, ["Reordered.pdf"])
        XCTAssertEqual(media.results.count, 1)
        let result = try XCTUnwrap(media.results.first)
        XCTAssertEqual(media.latestResultID, result.id)
        XCTAssertNotEqual(result.id, quick.id)
        XCTAssertTrue(result.stored)
        let share = try await result.prepared(name: "Stale draft")
        XCTAssertEqual(share.files.map(\.url), record.files)
        let url = try XCTUnwrap(share.files.first?.url)
        XCTAssertTrue(QLPreviewController.canPreview(url as NSURL))
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(pdf.pageCount, 2)
        let a = try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox)
        let b = try XCTUnwrap(pdf.page(at: 1)).bounds(for: .mediaBox)
        XCTAssertGreaterThan(a.width, a.height)
        XCTAssertGreaterThan(b.height, b.width)
        XCTAssertEqual(try [first, second].map { try Data(contentsOf: $0) }, originals)
        try await repository.remove(record)
        await media.acceptLayout(record)
        XCTAssertTrue(media.results.isEmpty)
        XCTAssertNotNil(media.failure)
    }

    @MainActor
    func testNamedExportsUseTheSameFilesForPreviewShareAndLocalCopies() async throws {
        let source = try directory().appendingPathComponent("two-pages.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 110, height: 160)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: source) { context in
            for color in [UIColor.blue, UIColor.red] {
                context.beginPage()
                context.cgContext.setFillColor(color.cgColor)
                context.cgContext.fill(bounds.insetBy(dx: 8, dy: 8))
            }
        }
        let input = try MediaFile(source)
        let session = MediaSession()
        let repository = Repository(root: try directory())
        for format in [DocumentTool.png, .long, .jpg] {
            session.resetResults()
            XCTAssertTrue(session.results.isEmpty)
            XCTAssertNil(session.latestResultID)
            session.perform(importing: false) { folder, _ in
                try await MediaProcessor.run(.fromPDF, [input], nil, "", folder, pdfFormat: format)
            }
            await session.work?.value
            XCTAssertNil(session.failure)
            let batch = try XCTUnwrap(session.results.first)
            let ext = format == .jpg ? "jpg" : "png"
            let expected = format == .long ? ["Report.png"] : ["Report-001.\(ext)", "Report-002.\(ext)"]
            XCTAssertEqual(batch.files.count, expected.count)
            for file in batch.files { XCTAssertTrue(QLPreviewController.canPreview(file.url as NSURL)) }
            let named = try await batch.prepared(name: "Report.\(ext)")
            defer { withExtendedLifetime(named) {} }
            XCTAssertEqual(named.files.map { $0.url.lastPathComponent }, expected)
            let last = try XCTUnwrap(batch.files.last)
            let single = try await batch.prepared(name: "Report", only: last.url)
            defer { withExtendedLifetime(single) {} }
            XCTAssertEqual(single.files.map { $0.url.lastPathComponent }, Array(expected.suffix(1)))
            let singleURL = try XCTUnwrap(single.files.first?.url)
            XCTAssertEqual(try Data(contentsOf: singleURL), try Data(contentsOf: last.url))
            let invalid = try XCTUnwrap(session.store(batch, name: "../bad", format: format, repository: repository))
            await invalid.value
            XCTAssertNotNil(session.exportFailure)
            XCTAssertFalse(session.locked)
            XCTAssertEqual(session.results.first?.files.map(\.url), batch.files.map(\.url))
            let saving = try XCTUnwrap(session.store(batch, name: "Report", format: format, repository: repository))
            // The lock is synchronous, before the repository actor runs.
            XCTAssertTrue(session.locked)
            session.resetResults()
            XCTAssertEqual(session.latestResultID, batch.id)
            XCTAssertNil(session.store(batch, name: "Duplicate", format: format, repository: repository))
            await saving.value
            XCTAssertNil(session.exportFailure)
            XCTAssertFalse(session.locked)
            let stored = try XCTUnwrap(session.results.first)
            XCTAssertEqual(stored.id, batch.id)
            XCTAssertTrue(stored.stored)
            XCTAssertNil(session.store(batch, name: "Stale", format: format, repository: repository))
            let share = try await stored.prepared(name: "")
            XCTAssertEqual(share.files.map { $0.url.lastPathComponent }, expected)
            for (saved, draft) in zip(share.files, named.files) {
                XCTAssertEqual(try Data(contentsOf: saved.url), try Data(contentsOf: draft.url))
            }
        }
        let records = try await repository.records()
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(Set(records.map(\.operation)), Set(["png", "long", "jpg"]))
    }

    @MainActor
    func testLateCancelledInputsAndFailedJobsAreDiscardedBeforeUnlock() async throws {
        let editor = DocumentSession()
        defer { editor.finish() }
        let source = try image(in: directory(), name: "original.png", landscape: false)
        editor.load([source])
        await editor.work?.value
        let original = try XCTUnwrap(editor.files.first)
        var attempt: URL?
        editor.addInputs { folder, _ in
            attempt = folder
            let copied = try await DocumentSession.copy([source], folder)
            editor.cancel()
            return copied
        }
        await editor.work?.value
        let cancelled = try XCTUnwrap(attempt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelled.path))
        XCTAssertNil(editor.failure)
        XCTAssertEqual(editor.files, [original])
        editor.addInputs { folder, _ in
            attempt = folder
            try Data([1]).write(to: folder.appendingPathComponent("partial"))
            throw DocumentIssue.write
        }
        await editor.work?.value
        let failed = try XCTUnwrap(attempt)
        XCTAssertNotEqual(failed, cancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
        XCTAssertNotNil(editor.failure)
        XCTAssertEqual(try Data(contentsOf: original), try Data(contentsOf: source))
        editor.saving = true
        editor.load([source])
        XCTAssertTrue(editor.busy)
        XCTAssertNil(editor.work)
        editor.saving = false
        XCTAssertFalse(editor.busy)
    }

    @MainActor
    func testCancelledOutputDiscardsOnlyCurrentAttemptAndKeepsRetryCheckpoint() async throws {
        let editor = DocumentSession()
        defer { editor.finish() }
        let source = try image(in: directory(), name: "input.png", landscape: true)
        var blank = DocumentStep(tool: .insertBlank)
        blank.layout.insertion = .after
        blank.layout.page = 23
        let workflow = Recipe(name: "Retry", steps: [.init(tool: .compose), blank])
        var interruption: Recipe.Interruption?
        editor.process { folder, progress in
            try await workflow.run([source], folder: folder, progress: progress)
        } ready: { _ in XCTFail("Invalid insertion succeeded") } interrupted: { interruption = $0 }
        await editor.work?.value
        let retry = try XCTUnwrap(interruption)
        let checkpoint = try XCTUnwrap(retry.inputs.first)
        let before = try Data(contentsOf: checkpoint)
        var corrected = retry.step
        corrected.layout.page = 1
        var attempt: URL?
        var cancelled = false
        editor.process { folder, progress in
            attempt = folder
            let output = try await retry.resume(corrected, folder: folder, progress: progress)
            progress.cancel()
            return output
        } ready: { _ in XCTFail("Cancelled output presented") } interrupted: { _ in
            XCTFail("Cancellation replaced the checkpoint")
        } onCancel: { cancelled = true }
        await editor.work?.value
        XCTAssertTrue(cancelled)
        XCTAssertNil(editor.preview)
        let discarded = try XCTUnwrap(attempt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: discarded.path))
        XCTAssertEqual(try Data(contentsOf: checkpoint), before)
        editor.process { folder, progress in
            try await retry.resume(corrected, folder: folder, progress: progress)
        } ready: { _ in } interrupted: { _ in XCTFail("Lost checkpoint") }
        await editor.work?.value
        try DocumentDisk.verify(XCTUnwrap(editor.preview?.files.first), pages: 2)
    }
}
#endif
