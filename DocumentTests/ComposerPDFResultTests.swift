#if os(iOS) && canImport(iToolbox)
import UIKit
import XCTest
@testable import iToolbox

final class ComposerPDFResultTests: XCTestCase {
    func testWorkspaceOffersAllSharedSinglePDFDestinationsWithoutImageDuplicates() {
        let single = ComposerPDFResult.workspaceTools(single: true)
        let multiple = ComposerPDFResult.workspaceTools(single: false)
        XCTAssertEqual(multiple, [.compress, .crop, .watermark, .sign, .store])
        XCTAssertEqual(single, [.compress, .crop, .watermark, .sign, .searchable, .word, .slides, .store])
        XCTAssertFalse(single.contains(.jpg)) // Workspace already has a combined image selector.
        for tool in ComposerPDFResult.nextTools where tool != .jpg {
            XCTAssertTrue(single.contains(tool))
        }
    }

    @MainActor
    private func product() throws -> DocumentProduct {
        let folder = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(folder) }
        let original = folder.appending(path: "Original.pdf")
        let result = folder.appending(path: "Output.PDF")
        for (url, pages) in [(original, 1), (result, 2)] {
            // Render each fixture independently. A reused PDF context can leave
            // the second destination absent even when writePDF returns normally.
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
            let bytes = renderer.pdfData { context in
                for _ in 0..<pages {
                    context.beginPage()
                    context.cgContext.fill(CGRect(x: 15, y: 20, width: 90, height: 60))
                }
            }
            try bytes.write(to: url, options: [.withoutOverwriting, .completeFileProtection])
            try DocumentDisk.verify(url, pages: pages)
        }
        XCTAssertNotEqual(try Data(contentsOf: original), try Data(contentsOf: result))
        return DocumentProduct(files: [result], baseline: original)
    }

    @MainActor
    func testDirectShareUsesResultAndCleansOnlyItsOwnCopy() async throws {
        let product = try product()
        let file = try XCTUnwrap(product.files.first)
        let bytes = try Data(contentsOf: file)
        for (name, expected) in [("  结算.v2.pdf  ", "结算.v2.PDF"), ("   ", "Output.PDF"), ("Q1", "Q1.PDF")] {
            let result = try XCTUnwrap(ComposerPDFResult(product, name: name))
            var item: PDFResultShare? = try await result.prepareShare()
            let copy = try XCTUnwrap(item?.url)
            XCTAssertEqual(copy.lastPathComponent, expected)
            XCTAssertNotEqual(copy.deletingLastPathComponent(), file.deletingLastPathComponent())
            XCTAssertEqual(try Data(contentsOf: copy), bytes)
            if name == "Q1" {
                // The activity completed or was cancelled while the sheet still owns its item.
                item?.finish()
            } else {
                // Preview closed between preparing the file and presenting the sheet.
                item = nil
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.deletingLastPathComponent().path))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            try DocumentDisk.verify(XCTUnwrap(product.baseline), pages: 1)
        }
    }

    @MainActor
    func testCancelledPreparationDoesNotPresentOrRemoveTheResult() async throws {
        let product = try product()
        let result = try XCTUnwrap(ComposerPDFResult(product, name: "Copy"))
        let task = Task { @MainActor in try await result.prepareShare() }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled share returned a file")
        } catch is CancellationError {}
        try DocumentDisk.verify(XCTUnwrap(product.files.first), pages: 2)
    }

    @MainActor
    func testCompressionImportsResultOnceAndLeavesPreviousPreviewIntact() async throws {
        let parent = DocumentSession()
        let child = DocumentSession()
        defer { parent.finish(); child.finish() }
        parent.preview = try product()
        let preview = try XCTUnwrap(parent.preview)
        let source = try XCTUnwrap(preview.files.first)
        let bytes = try Data(contentsOf: source)
        let result = try XCTUnwrap(ComposerPDFResult(preview, name: "报告.pdf"))
        let launch = try result.compression()
        XCTAssertEqual(launch.tool, .compress)
        XCTAssertEqual(launch.files, [source])
        XCTAssertEqual(launch.pdfStem, "报告")
        child.load(launch)
        await child.work?.value
        XCTAssertNil(child.failure)
        let inputs = child.files
        XCTAssertEqual(inputs.map(\.lastPathComponent), ["报告.PDF"])
        let staged = try XCTUnwrap(inputs.first)
        XCTAssertNotEqual(staged, source)
        XCTAssertEqual(try Data(contentsOf: staged), bytes)
        child.process { folder, progress in
            try await Composer.convert(.init(tool: .compress, target: 2_000_000), files: inputs,
                                       in: folder, progress: progress)
        } ready: { _ in } interrupted: { XCTFail($0.localizedDescription) }
        await child.work?.value
        XCTAssertNil(child.failure)
        XCTAssertEqual(child.preview?.baseline, staged)
        try DocumentDisk.verify(XCTUnwrap(child.preview?.files.first), pages: 2)
        child.finish()
        XCTAssertEqual(parent.preview?.files, [source])
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        try DocumentDisk.verify(XCTUnwrap(parent.preview?.baseline), pages: 1)
    }

    @MainActor
    func testNextToolsReceiveOnlyTheNamedResultAndDeclineIncompatibleSteps() async throws {
        let preview = try product()
        let url = try XCTUnwrap(preview.files.first)
        let result = try XCTUnwrap(ComposerPDFResult(preview, name: "审核副本.PDF"))
        let tools = ComposerPDFResult.nextTools
        XCTAssertEqual(Set(tools).count, tools.count)
        XCTAssertEqual(tools.first, .compress)
        XCTAssertTrue(tools.contains(.word) && tools.contains(.sign) && tools.contains(.watermark))
        for tool in DocumentTool.allCases {
            guard tools.contains(tool) else {
                XCTAssertThrowsError(try result.launch(tool))
                continue
            }
            XCTAssertTrue(tool.accepts(url))
            let launch = try result.launch(tool)
            XCTAssertEqual(launch.tool, tool)
            XCTAssertEqual(launch.files, [url])
            XCTAssertNotEqual(launch.files.first, preview.baseline)
            XCTAssertEqual(launch.pdfStem, "审核副本")
            let child = DocumentSession()
            child.load(launch)
            await child.work?.value
            XCTAssertNil(child.failure)
            XCTAssertEqual(child.files.map(\.lastPathComponent), ["审核副本.PDF"])
            try DocumentDisk.verify(XCTUnwrap(child.files.first), pages: 2)
            child.finish()
        }
        try DocumentDisk.verify(url, pages: 2)
        try DocumentDisk.verify(XCTUnwrap(preview.baseline), pages: 1)
    }

    @MainActor
    func testPublishedCompressionUsesSavedNameAndFile() async throws {
        let product = try product()
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let record = try await Repository(root: root).publish(product.files, name: "Saved", operation: "compose")
        let result = try XCTUnwrap(ComposerPDFResult(product, published: record, name: "Old name"))
        let launch = try result.compression()
        XCTAssertEqual(launch.files, record.files)
        XCTAssertNil(launch.pdfStem)
    }

    @MainActor
    func testRejectsInvalidEditsAndNonPDFOrSpecialProducts() async throws {
        let product = try product()
        let file = try XCTUnwrap(product.files.first)
        for name in ["../escape", ".pdf", String(repeating: "a", count: 216) + ".pdf"] {
            let result = try XCTUnwrap(ComposerPDFResult(product, name: name))
            XCTAssertThrowsError(try result.compression())
            do {
                _ = try await result.prepareShare()
                XCTFail("Invalid filename accepted")
            } catch is DocumentIssue {}
        }
        let word = file.deletingPathExtension().appendingPathExtension("docx")
        for files in [[], [word], [file, file], [file, word]] {
            XCTAssertNil(ComposerPDFResult(DocumentProduct(files: files, baseline: file), name: "Name"))
        }
        let archive = DocumentProduct(files: [file], archiveFolder: file.deletingLastPathComponent())
        XCTAssertNil(ComposerPDFResult(archive, name: "Name"))
        try DocumentDisk.verify(file, pages: 2)
    }
}
#endif
