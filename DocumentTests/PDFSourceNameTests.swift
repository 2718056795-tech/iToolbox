#if os(iOS) && canImport(iToolbox)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class PDFSourceNameTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(folder) }
        return folder
    }

    @MainActor
    private func pdf(_ name: String, _ markers: [String]) throws -> URL {
        let url = try directory().appendingPathComponent(name)
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 160)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { context in
            for marker in markers {
                context.beginPage()
                (marker as NSString).draw(at: CGPoint(x: 22, y: 45), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
        }
        return url
    }

    @MainActor
    private func finish(_ session: PDFSession) async throws {
        for _ in 0..<500 where session.busy { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.failure)
        XCTAssertNil(session.importIssue)
    }

    @MainActor
    private func save(_ launch: DocumentLaunch, inputs: [URL], names: [String]) async throws -> [URL] {
        let composer = Composer(launch: launch)
        let step = DocumentStep(tool: launch.tool, wordMode: .text)
        let output = try await Composer.convert(step, files: inputs, in: directory(), progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(output.files.map(\.lastPathComponent), names)
        let base = try DocumentOutputName.base(composer.defaultName, files: output.files)
        XCTAssertNil(base, "The preview default must keep each generated name")
        let repository = try Repository(root: directory())
        let saved = try await repository.publish(output.files, name: base, operation: launch.tool.rawValue)
        XCTAssertEqual(saved.names, names)
        let reloaded = try await repository.records()
        XCTAssertEqual(reloaded.first?.names, names)
        XCTAssertEqual(try saved.files.map { try Data(contentsOf: $0) },
                       try output.files.map { try Data(contentsOf: $0) })
        return saved.files
    }

    private func wordBody(_ file: URL) throws -> String {
        let bytes = try Data(contentsOf: file)
        let xml = try OfficeText.archiveMember(bytes, name: "word/document.xml")
        return String(decoding: xml, as: UTF8.self)
    }

    @MainActor
    func testWorkspaceWordKeepsOriginalNameThroughResetAppendSaveAndZIP() async throws {
        let stem = "账单👩🏽‍💻.Q1"
        let first = try pdf(stem + ".pdf", ["ALPHA"])
        let second = try pdf(stem + ".pdf", ["BRAVO"])
        let original = try Data(contentsOf: first)
        let workspace = PDFSession()
        workspace.add([.picked(first, format: .pdf)])
        try await finish(workspace)
        workspace.prepare(.word)
        let launch = try XCTUnwrap(workspace.action)
        let staged = try XCTUnwrap(launch.files.first)
        XCTAssertEqual(staged, workspace.book.pages.first?.file)
        XCTAssertNotEqual(staged, first)
        XCTAssertEqual(launch.pdfStem, stem)
        workspace.reset()
        let editor = DocumentSession()
        defer { editor.finish() }
        editor.load(launch)
        await editor.work?.value
        XCTAssertNil(editor.failure)
        XCTAssertEqual(editor.files.first?.lastPathComponent, first.lastPathComponent)
        editor.receive([.picked(second, format: .pdf)])
        await editor.work?.value
        XCTAssertNil(editor.failure)
        XCTAssertEqual(editor.files.map(\.lastPathComponent), [stem + ".pdf", stem + " (2).pdf"])
        let names = [stem + ".docx", stem + " (2).docx"]
        let words = try await save(launch, inputs: editor.files, names: names)
        XCTAssertTrue(try wordBody(words[0]).contains("ALPHA"))
        XCTAssertTrue(try wordBody(words[1]).contains("BRAVO"))
        let job = try directory()
        let zip = try ArchiveEngine.run(words, into: job, extract: false, progress: Progress(totalUnitCount: 1))
        let unpacked = try ArchiveEngine.unpack(zip, into: job, progress: Progress(totalUnitCount: 1)).files
        XCTAssertEqual(unpacked.map(\.lastPathComponent), names)
        XCTAssertEqual(try unpacked.map { try Data(contentsOf: $0) }, try words.map { try Data(contentsOf: $0) })
        XCTAssertEqual(try Data(contentsOf: staged), original)
        XCTAssertEqual(try Data(contentsOf: first), original)
    }

    @MainActor
    func testSelectionAndSameNamedMixedSourcesUseDistinctNamesAndCorrectPages() async throws {
        let first = try pdf("报告.pdf", ["ALPHA", "BRAVO"])
        let second = try pdf("报告.pdf", ["DELTA"])
        let workspace = PDFSession()
        workspace.add([.picked(first, format: .pdf), .picked(second, format: .pdf)])
        try await finish(workspace)
        let selected = tr("选页-", "Selection-") + "报告"
        let mixed = tr("整理后的页面", "Organized pages")
        for (range, stem, markers) in [("2", selected, ["BRAVO"]), ("2-3", mixed, ["BRAVO", "DELTA"]), ("3", "报告", ["DELTA"])] {
            workspace.edit { try $0.select(range) }
            workspace.prepare(.word)
            try await finish(workspace)
            let launch = try XCTUnwrap(workspace.action)
            workspace.action = nil
            XCTAssertEqual(launch.pdfStem, stem)
            let editor = DocumentSession()
            defer { editor.finish() }
            editor.load(launch)
            await editor.work?.value
            XCTAssertNil(editor.failure)
            XCTAssertEqual(editor.files.first?.lastPathComponent, stem + ".pdf")
            let words = try await save(launch, inputs: editor.files, names: [stem + ".docx"])
            let body = try wordBody(XCTUnwrap(words.first))
            workspace.export(.text)
            try await finish(workspace)
            let textFile = try XCTUnwrap(workspace.output?.files.first?.url)
            XCTAssertEqual(textFile.lastPathComponent, stem + ".txt")
            let text = try String(contentsOf: textFile, encoding: .utf8)
            for marker in ["ALPHA", "BRAVO", "DELTA"] {
                XCTAssertEqual(body.contains(marker), markers.contains(marker))
                XCTAssertEqual(text.contains(marker), markers.contains(marker))
            }
            workspace.output = nil
        }
    }

    @MainActor
    func testImagesAndTextKeepNamesInMixedBatchAndAcceptExplicitRename() async throws {
        let stem = "家庭👨‍👩‍👧‍👦"
        let first = try pdf(stem + ".PDF", ["ALPHA", "BRAVO"])
        let second = try pdf(stem + ".pdf", ["DELTA"])
        let editor = DocumentSession()
        defer { editor.finish() }
        editor.receive(ImportItem.documents([first, second], format: .pdf))
        await editor.work?.value
        XCTAssertNil(editor.failure)
        let other = stem + " (2)"
        let jpg = try await save(DocumentLaunch(tool: .jpg), inputs: editor.files,
                                 names: [stem + "-001.jpg", stem + "-002.jpg", other + ".jpg"])
        XCTAssertTrue(jpg.allSatisfy { UIImage(contentsOfFile: $0.path) != nil })
        let long = try await save(DocumentLaunch(tool: .long), inputs: editor.files,
                                  names: [stem + ".png", other + ".png"])
        XCTAssertTrue(long.allSatisfy { UIImage(contentsOfFile: $0.path) != nil })
        let text = try await save(DocumentLaunch(tool: .extractText), inputs: editor.files,
                                  names: [stem + ".txt", other + ".txt"])
        XCTAssertTrue(try String(contentsOf: text[0], encoding: .utf8).contains("BRAVO"))
        XCTAssertTrue(try String(contentsOf: text[1], encoding: .utf8).contains("DELTA"))
        let base = try DocumentOutputName.base("副本.jpg", files: jpg)
        let repository = try Repository(root: directory())
        let renamed = try await repository.publish(jpg, name: base, operation: "jpg")
        XCTAssertEqual(renamed.names, ["副本-001.jpg", "副本-002.jpg", "副本-003.jpg"])
    }

    @MainActor
    func testLongWorkspaceNameReservesTheWordExtensionWithoutSplittingEmoji() async throws {
        let prefix = String(repeating: "A", count: 200)
        let stem = prefix + "👩🏽‍💻"
        XCTAssertEqual(stem.utf8.count, 215)
        let original = try pdf(stem + ".pdf", ["ALPHA", "BRAVO"])
        let workspace = PDFSession()
        workspace.add([.picked(original, format: .pdf)])
        try await finish(workspace)
        workspace.prepare(.word)
        let launch = try XCTUnwrap(workspace.action)
        let editor = DocumentSession()
        defer { editor.finish() }
        editor.load(launch)
        await editor.work?.value
        XCTAssertNil(editor.failure)
        XCTAssertEqual(editor.files.first?.lastPathComponent, original.lastPathComponent)
        _ = try await save(launch, inputs: editor.files, names: [prefix + ".docx"])

        workspace.action = nil
        workspace.edit { try $0.select("2") }
        workspace.prepare(.jpg)
        try await finish(workspace)
        let selection = try XCTUnwrap(workspace.action)
        let qualifier = tr("选页-", "Selection-")
        XCTAssertEqual(selection.pdfStem, qualifier + stem)
        let selected = try XCTUnwrap(selection.files.first)
        try DocumentDisk.verify(selected, pages: 1)
        workspace.export(.text)
        try await finish(workspace)
        let text = try XCTUnwrap(workspace.output?.files.first?.url)
        XCTAssertEqual(text.lastPathComponent, qualifier + prefix + ".txt")
        XCTAssertTrue(try String(contentsOf: text, encoding: .utf8).contains("BRAVO"))
    }

    @MainActor
    func testFailedBatchAndInvalidWorkspaceNameCannotOverwriteEarlierInput() async throws {
        let good = try pdf("original.pdf", ["ALPHA"])
        let invalid = try pdf("unsafe\u{202E}.pdf", ["BRAVO"])
        let editor = DocumentSession()
        defer { editor.finish() }
        editor.receive([.picked(good, format: .pdf)])
        await editor.work?.value
        let retained = try XCTUnwrap(editor.files.first)
        let bytes = try Data(contentsOf: retained)
        let folder = try directory()
        do {
            let items = ImportItem.documents([good, invalid], format: .pdf)
            _ = try await DocumentSession.stage(items, in: folder, progress: Progress(totalUnitCount: 2))
            XCTFail("Unsafe input must abort staging")
        } catch {
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
        editor.load(DocumentLaunch(tool: .word, files: [good], pdfStem: "../original"))
        await editor.work?.value
        XCTAssertNotNil(editor.failure)
        XCTAssertEqual(editor.files, [retained])
        XCTAssertEqual(try Data(contentsOf: retained), bytes)
        XCTAssertEqual(try Data(contentsOf: good), bytes)
    }

    func testOnlyBlankLabelsUseFallbackAndUntrustedComponentsCannotEscape() throws {
        let folder = try directory()
        let fallback = tr("文档", "Document")
        for label in ["", "   ", "  .pdf"] {
            let file = try DocumentDisk.importDestination(label, into: folder, excluding: [], copiedExtension: "pdf")
            XCTAssertEqual(file.lastPathComponent, fallback + ".pdf")
        }
        for name in ["../out.pdf", "A/B.pdf", ".hidden.pdf", "A\\B.pdf", "A:b.pdf", "a\0.pdf",
                     "abc\u{202E}.pdf", "👩‍💻\u{200D}.pdf", "\t.pdf", "a.jpg", "a.pdf\n"] {
            XCTAssertThrowsError(try DocumentDisk.importDestination(name, into: folder, excluding: [], copiedExtension: "pdf"))
        }
        XCTAssertThrowsError(try DocumentDisk.importDestination("", into: folder, excluding: [], copiedExtension: "../pdf"))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testExportNamesStayInJobAndNeverOverwriteOrRenameAnInput() throws {
        let job = try directory()
        let outside = try directory().appendingPathComponent("other.txt")
        let inside = job.appendingPathComponent("report.txt")
        let result = job.appendingPathComponent("output.txt")
        for file in [outside, inside, result] {
            try file.lastPathComponent.write(to: file, atomically: true, encoding: .utf8)
        }
        let progress = Progress(totalUnitCount: 1)
        func rename(_ file: URL, _ stem: String) throws -> [URL] {
            try DocumentDisk.namePDFExports([file], stem: stem, in: job, progress: progress)
        }
        XCTAssertThrowsError(try rename(outside, "report"))
        XCTAssertThrowsError(try rename(result, "../report"))
        XCTAssertEqual(try rename(result, "output"), [result])
        let renamed = try XCTUnwrap(rename(result, "report").first)
        XCTAssertEqual(renamed.lastPathComponent, "report (2).txt")
        progress.cancel()
        XCTAssertThrowsError(try rename(renamed, "cancelled")) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "output.txt")
        XCTAssertEqual(try String(contentsOf: inside, encoding: .utf8), "report.txt")
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "other.txt")
    }
}
#endif
