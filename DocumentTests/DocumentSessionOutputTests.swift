#if targetEnvironment(simulator)
import CoreImage
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class DocumentSessionOutputTests: XCTestCase {
    @MainActor
    private func scans(_ count: Int, in session: DocumentSession) async throws -> [URL] {
        session.addCaptures { folder, progress in
            try CameraPages.write(count: count, in: folder, previous: [], progress: progress) { index in
                Imaging.canvas(CGSize(width: 240 + index * 30, height: 320)) { graphics in
                    graphics.setFillColor((index.isMultiple(of: 2) ? UIColor.red : .blue).cgColor)
                    graphics.fill(CGRect(x: 20, y: 30, width: 140, height: 210))
                }
            }
        }
        await session.work?.value
        XCTAssertNil(session.failure)
        guard session.files.count == count else { throw DocumentIssue.write }
        XCTAssertEqual(session.pendingCaptures, Set(session.files))
        return session.files
    }

    private func assertRemoved(_ urls: [URL], file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<100 {
            if !urls.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Expired job still present", file: file, line: line)
    }

    // End the async recovery frame (including copies held by XCTest and the
    // retry closures) before checking that no preview retained the checkpoint.
    @MainActor
    private func retryTwice(_ recipe: Recipe, _ inputs: [URL], in session: DocumentSession) async throws -> URL {
        var failure: Recipe.Interruption?
        session.process { folder, progress in
            do {
                return try await recipe.run(inputs, folder: folder, progress: progress)
            } catch let error as Recipe.Interruption {
                XCTAssertTrue(error.jobs.isEmpty)
                throw error
            }
        } ready: { _ in XCTFail("Invalid insertion succeeded") } interrupted: { failure = $0 }
        await session.work?.value
        XCTAssertEqual(failure?.index, 2)
        let checkpoint = try XCTUnwrap(failure?.inputs.first)
        XCTAssertTrue(failure?.jobs.contains(where: { $0.contains(checkpoint) }) == true)
        try DocumentDisk.verify(checkpoint, pages: 1)
        var failedFolder: URL?
        do {
            let retry = try XCTUnwrap(failure)
            session.process { folder, progress in
                failedFolder = folder
                return try await retry.resume(retry.step, folder: folder, progress: progress)
            } ready: { _ in XCTFail("Invalid retry succeeded") } interrupted: { failure = $0 }
            await session.work?.value
        }
        try await assertRemoved([XCTUnwrap(failedFolder)])
        XCTAssertEqual(failure?.inputs, [checkpoint])
        XCTAssertTrue(failure?.jobs.contains(where: { $0.contains(checkpoint) }) == true)
        do {
            let retry = try XCTUnwrap(failure)
            var fixed = retry.step
            fixed.layout.page = 1
            session.process { folder, progress in
                try await retry.resume(fixed, folder: folder, progress: progress)
            } ready: { _ in } interrupted: { XCTFail($0.localizedDescription) }
            await session.work?.value
            try DocumentDisk.verify(checkpoint, pages: 1)
        }
        XCTAssertFalse(session.preview?.jobs.contains(where: { $0.contains(checkpoint) }) ?? true)
        return checkpoint
    }

    @MainActor
    func testOddOnlyRetryAndPageExtractionDoNotReleaseSkippedScan() async throws {
        let root = try DocumentDisk.job()
        let session = DocumentSession()
        defer { session.finish(); DocumentDisk.clean(root) }
        let inputs = try await scans(2, in: session)
        let skipped = try Data(contentsOf: inputs[1])
        var odd = DocumentStep(tool: .oddEven)
        odd.layout.parity = .odd
        var blank = DocumentStep(tool: .insertBlank)
        blank.layout.insertion = .before
        blank.layout.page = 23
        let recipe = Recipe(name: "Select", steps: [.init(tool: .compose), odd, blank, .init(tool: .pages)])
        let checkpoint = try await retryTwice(recipe, inputs, in: session)
        try await assertRemoved([checkpoint])
        let book = try XCTUnwrap(session.preview?.book)
        let map = try XCTUnwrap(session.preview?.pageSources)
        let first = try XCTUnwrap(book.pages.first)
        let last = try XCTUnwrap(book.pages.last)
        XCTAssertEqual(book.pages.count, 2)
        XCTAssertTrue(map.page(first.file, first.index).isEmpty)
        XCTAssertEqual(map.page(last.file, last.index), [inputs[0]])
        XCTAssertEqual(session.previewCaptures, [inputs[0]])
        session.start { folder, progress in
            try await Composer.extract([last], folder, progress, from: book, inputs: inputs,
                                       captures: Set(inputs), steps: recipe.steps.map(\.tool), sources: map)
        } commit: { session.extracted($0.0, captures: $0.1) }
        await session.work?.value
        let files = try XCTUnwrap(session.preview?.files)
        let saved = try await session.publish(files, captures: Set(inputs), name: nil, operation: "workflow",
                                              repository: Repository(root: root))
        try DocumentDisk.verify(XCTUnwrap(saved.files.first), pages: 1)
        XCTAssertEqual(session.pendingCaptures, [inputs[1]])
        XCTAssertEqual(try Data(contentsOf: inputs[1]), skipped)
        try await assertRemoved([last.file])
    }

    @MainActor
    func testCombinedSheetUsesReorderedInputsAndOnlySelectedSheet() async throws {
        let root = try DocumentDisk.job()
        let session = DocumentSession()
        defer { session.finish(); DocumentDisk.clean(root) }
        let inputs = try await scans(3, in: session)
        session.files.swapAt(0, 2)
        let ordered = session.files
        let recipe = Recipe(name: "Sheets", steps: [.init(tool: .filter), .init(tool: .compose),
                                                     .init(tool: .nUp), .init(tool: .pages)])
        let draft = try await recipe.run(ordered, folder: root, progress: Progress(totalUnitCount: 1))
        let book = try XCTUnwrap(draft.book)
        XCTAssertEqual(book.pages.count, 2)
        let sheet = try XCTUnwrap(book.pages.first)
        let selected = try await Composer.extract([sheet], root, Progress(totalUnitCount: 1), from: book,
                                                  inputs: ordered, captures: Set(inputs), steps: recipe.steps.map(\.tool),
                                                  sources: draft.pageSources)
        XCTAssertEqual(selected.1, [inputs[2], inputs[1]])
        try DocumentDisk.verify(XCTUnwrap(selected.0.files.first), pages: 1)
    }

    @MainActor
    func testBarcodeTextAndIndependentSpreadsheetLeaveScanAndDraftIntact() async throws {
        let root = try DocumentDisk.job()
        let session = DocumentSession()
        defer { session.finish(); DocumentDisk.clean(root) }
        let repository = Repository(root: root)
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data("SCAN-327".utf8), forKey: "inputMessage")
        let raw = try XCTUnwrap(filter.outputImage)
        let qr = try XCTUnwrap(CIContext(options: [.useSoftwareRenderer: true]).createCGImage(raw, from: raw.extent))
        session.addCaptures { folder, p in
            try CameraPages.write(count: 1, in: folder, previous: [], progress: p) { _ in
                let size = CGFloat(qr.width) * 16
                return Imaging.canvas(CGSize(width: size + 192, height: size + 192)) { context in
                    context.interpolationQuality = .none
                    UIImage(cgImage: qr).draw(in: CGRect(x: 96, y: 96, width: size, height: size))
                }
            }
        }
        await session.work?.value
        let scan = try XCTUnwrap(session.files.first)
        session.process { folder, p in
            try await DocumentStep(tool: .barcodes).run([scan], in: folder, progress: p)
        } ready: { _ in } interrupted: { XCTFail($0.localizedDescription) }
        await session.work?.value
        let codes = try XCTUnwrap(session.preview?.files)
        XCTAssertTrue(session.previewCaptures.isEmpty)
        let record = try await session.publish(codes, captures: [scan], name: nil, operation: "barcodes",
                                               repository: repository)
        XCTAssertTrue(try String(contentsOf: XCTUnwrap(record.files.first), encoding: .utf8).contains("SCAN-327"))
        XCTAssertEqual(session.pendingCaptures, [scan])

        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [["Item", "Price"], ["A", "-3.5"]])
        session.process { _, _ in
            DocumentProduct(files: [], tables: [ReviewTable(table: table, input: .image(scan))])
        } ready: { _ in } interrupted: { XCTFail($0.localizedDescription) }
        await session.work?.value
        var preview: DocumentProduct?
        session.tablePreview([table], as: .csv) { preview = $0 }
        await session.work?.value
        let csv = try XCTUnwrap(preview?.files.first)
        let saved = try await session.publish([csv], captures: [], name: nil, operation: "table", repository: repository)
        XCTAssertEqual(try Data(contentsOf: csv), table.csv())
        preview = nil
        try await assertRemoved([csv])
        XCTAssertEqual(session.preview?.tables.first?.table.rows, table.rows)
        XCTAssertEqual(session.pendingCaptures, [scan])
        try DocumentDisk.verify(scan)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(saved.files.first)), table.csv())
    }

    @MainActor
    func testRepeatedCompositionReclaimsJobsAndKeepsSourceNameThroughSaveAndZIP() async throws {
        let root = try DocumentDisk.job()
        let session = DocumentSession()
        defer { session.finish(); DocumentDisk.clean(root) }
        let inputs = try await scans(1, in: session)
        let scan = try XCTUnwrap(inputs.first)
        let expected = scan.stem + ".pdf"
        let compose = DocumentStep(tool: .compose, paper: .letter, horizontal: true)
        var recipe = Recipe(name: "Photos", steps: [.init(tool: .filter), compose, .init(tool: .compress, target: 1)])
        var held: DocumentProduct?
        var jobs = [URL]()
        for index in 0..<3 {
            let run = recipe
            session.process { folder, progress in
                jobs.append(folder)
                return try await run.run(inputs, folder: folder, progress: progress)
            } ready: { _ in } interrupted: { XCTFail($0.localizedDescription) }
            await session.work?.value
            if index == 0 { held = session.preview }
            XCTAssertEqual(session.preview?.files.first?.lastPathComponent, expected)
            XCTAssertEqual(session.preview?.misses, 1)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(jobs.last).path).count, 1)
        }
        guard jobs.count == 3 else { return XCTFail("Missing jobs") }
        try await assertRemoved([jobs[1]])
        try DocumentDisk.verify(XCTUnwrap(held?.files.first), pages: 1)
        held = nil
        try await assertRemoved([jobs[0]])
        let files = try XCTUnwrap(session.preview?.files)
        let original = try Data(contentsOf: XCTUnwrap(files.first))
        let record = try await session.publish(files, captures: session.previewCaptures,
                                               name: DocumentOutputName.base("", files: files), operation: "workflow",
                                               repository: Repository(root: root))
        XCTAssertEqual(record.names, [expected])
        XCTAssertTrue(session.pendingCaptures.isEmpty)
        recipe.steps.append(.init(tool: .zip))
        let zip = try await recipe.run(inputs, folder: root, progress: Progress(totalUnitCount: 1))
        let opened = try ArchiveEngine.unpack(zip.files, into: root, progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(opened.files.map(\.lastPathComponent), [expected])
        try DocumentDisk.verify(XCTUnwrap(opened.files.first), pages: 1)
        session.finish()
        try await assertRemoved([jobs[2], scan])
        let saved = try XCTUnwrap(record.files.first)
        XCTAssertEqual(try Data(contentsOf: saved), original)
        let page = try XCTUnwrap(PDFDocument(url: saved)?.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).size, CGSize(width: 792, height: 612))
    }
}
#endif
