import Foundation
import XCTest
#if canImport(iToolbox)
@testable import iToolbox
#else
@testable import ToolboxCore
#endif

final class DocumentIntakeRegressionTests: XCTestCase {
    private func directory() throws -> URL {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try manager.removeItem(at: root) }
        return root
    }

    // LiveContainer links <bundle>-Inbox to the guest's Inbox. The link is
    // a parent, not a selectable file. Redirect it before the worker starts.
    func testInboxAliasRetargetedBetweenTwoSelectionsOfTheSameName() async throws {
        let root = try directory()
        let output = try directory()
        let inbox = root.appendingPathComponent("tech.itoolbox.dev-Inbox", isDirectory: true)
        let source = inbox.appendingPathComponent("预算 #1 100%.TSV.TeMp")
        let manager = FileManager.default
        var items = [ImportItem]()
        for row in ["甲", "乙"] {
            let guest = try directory()
            try manager.createSymbolicLink(at: inbox, withDestinationURL: guest)
            try Data("项目\t数量\n\(row)\t02".utf8).write(to: source)
            #if canImport(UniformTypeIdentifiers)
            items.append(ImportItem.document(source, format: .documents))
            #else
            items.append(ImportItem.picked(source, format: .documents))
            #endif
            try manager.removeItem(at: inbox)
        }

        let second = try await items[1].copy(into: output)
        let first = try await items[0].copy(into: output)
        XCTAssertNotEqual(first.url, second.url)
        for (copy, row) in [(first, "甲"), (second, "乙")] {
            XCTAssertEqual(copy.name, "预算 #1 100%.TSV")
            XCTAssertEqual(copy.url.pathExtension, "tsv")
            XCTAssertTrue(try DocumentMarkdown.convert(copy.url, title: "").contains("| \(row) | 02 |"))
        }
    }

    func testFailedCaptureNeverFallsThroughToLaterFileWithSameName() async throws {
        let source = try directory().appendingPathComponent("短暂副本.txt")
        let output = try directory()
        let missing = ImportItem.picked(source, format: .documents)
        try Data("后来的一份".utf8).write(to: source)
        do {
            _ = try await missing.copy(into: output)
            XCTFail("前一次选择不应读到后来出现的文件")
        } catch ImportFailure.unavailable {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        let fresh = try await ImportItem.picked(source, format: .documents).copy(into: output)
        XCTAssertEqual(try DocumentMarkdown.convert(fresh.url, title: ""), "后来的一份")
    }

    func testCoordinatedNameDeterminesDecoderWhenProviderURLHasNoExtension() throws {
        let provider = try directory()
        let local = provider.appendingPathComponent(UUID().uuidString)
        try WordDocument.write(to: local) { try $0.append(text: "供方正文") }
        let opened = try OpenedImport(local, format: .documents, suggestedName: "修订.v2.DOCX.tmp")
        try FileManager.default.removeItem(at: local)
        let copy = try opened.copy(into: directory())
        XCTAssertEqual(opened.name, "修订.v2.DOCX")
        XCTAssertEqual(copy.pathExtension, "docx")
        XCTAssertTrue(try DocumentMarkdown.convert(copy, title: "").contains("供方正文"))
    }

    func testTemporaryPathDoesNotOverrideSelectedTextSizeLimit() throws {
        let source = try directory().appendingPathComponent("provider.pdf")
        try Data().write(to: source)
        let handle = try FileHandle(forWritingTo: source)
        try handle.truncate(atOffset: 4 * 1_048_576 + 1)
        try handle.close()
        XCTAssertThrowsError(try OpenedImport(source, format: .documents, suggestedName: "记录.TXT.temp")) {
            XCTAssertTrue($0.localizedDescription.contains("4 MB"))
        }
    }

    func testLocalFilesKeepLiteralTemporarySuffixAndZIPListingRemainsStrict() async throws {
        let source = try directory().appendingPathComponent("备份.ZIP.tmp")
        try Data("literal".utf8).write(to: source)
        let folder = FilteredFolder(url: source.deletingLastPathComponent())
        XCTAssertTrue(try folder.files(matching: .zipArchive).isEmpty)
        let copy = try await ImportItem.picked(source, format: .localFiles).copy(into: directory())
        XCTAssertEqual(copy.name, "备份.ZIP.tmp")
        XCTAssertEqual(try Data(contentsOf: copy.url), Data("literal".utf8))
        for name in ["备份.txt.tmp", "备份.zip.tmp.temp", "备份.tmp"] {
            XCTAssertThrowsError(try ImportFormat.zipArchive.importName(for: folder.url.appendingPathComponent(name)))
        }
    }

    func testForcedCopyOfZIPCanBeReopenedDespiteInPlaceRequest() async throws {
        let source = try directory().appendingPathComponent("归档.v2.ZIP.TeMp")
        try Data().write(to: source)
        let writer = try FileHandle(forWritingTo: source)
        var archive = OfficeArchive(file: writer)
        try archive.add("note.txt", "保留原文")
        try archive.finish()
        try writer.close()

        let item = ImportItem.picked(source, format: .zipArchive)
        try FileManager.default.removeItem(at: source)
        let copy = try await item.copy(into: directory())
        XCTAssertEqual(copy.name, "归档.v2.ZIP")
        XCTAssertEqual(copy.url.pathExtension, "zip")
        let member = try OfficeText.archiveMember(Data(contentsOf: copy.url), name: "note.txt")
        XCTAssertEqual(member, Data("保留原文".utf8))
    }

    func testDeferredSelectionCannotReadReplacementAtTheSamePath() async throws {
        let root = try directory()
        let source = root.appendingPathComponent("报告.txt")
        try Data("甲".utf8).write(to: source)
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        #if canImport(UniformTypeIdentifiers)
        let prefix = try (0..<64).map { index in
            let file = root.appendingPathComponent("\(index).txt")
            try Data([1]).write(to: file)
            return file
        }
        let item = ImportItem.documents(prefix + [source], format: .localFiles)[64]
        #else
        // The picker defers opening temporary files from index 64 onwards.
        let item = ImportItem.picked(source, format: .localFiles, captureNow: false)
        #endif
        // Keep the old inode alive and preserve length and modification time.
        let old = root.appendingPathComponent("old")
        try FileManager.default.moveItem(at: source, to: old)
        try Data("乙".utf8).write(to: source)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        try await assertChangedFileRejected(item)
    }

    func testCapturedDescriptorRejectsSameLengthRewrite() async throws {
        let source = try directory().appendingPathComponent("报告.txt")
        try Data("甲".utf8).write(to: source)
        // Do not rely on wall-clock delays or subsecond filesystem precision.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
                                              ofItemAtPath: source.path)
        let item = ImportItem.picked(source, format: .documents)
        let writer = try FileHandle(forWritingTo: source)
        try writer.write(contentsOf: Data("乙".utf8))
        try writer.close()
        try await assertChangedFileRejected(item)
    }

    private func assertChangedFileRejected(_ item: ImportItem) async throws {
        let folder = try directory()
        do {
            let copy = try await item.copy(into: folder)
            let body = try String(contentsOf: copy.url, encoding: .utf8)
            return XCTFail("选中后已变化的文件仍被导入为“\(body)”")
        } catch let error as ImportFailure {
            XCTAssertTrue(error.localizedDescription.contains("更改"))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    #if canImport(UniformTypeIdentifiers)
    func testForcedCopyKeepsWorkshopTypeChecks() throws {
        let root = try directory()
        for (format, ext) in [(ImportFormat.images, "PNG"), (.tableSources, "JPG"), (.tableSources, "PDF")] {
            let file = root.appendingPathComponent("选择." + ext)
            XCTAssertEqual(try format.importName(for: file.appendingPathExtension("tmp")), file)
            XCTAssertThrowsError(try format.importName(for: root.appendingPathComponent("错误.zip.tmp")))
        }
    }

    func testSelectedChildOfTemporaryFolderSurvivesRemoval() async throws {
        let root = try directory()
        let source = root.appendingPathComponent("临时.txt")
        try Data("原文件".utf8).write(to: source)
        let folder = FilteredFolder(url: root)
        let selected = try XCTUnwrap(folder.files(matching: .documents).first)
        let item = ImportItem.selected(selected, in: folder, format: .documents)
        try FileManager.default.removeItem(at: source)
        let copy = try await item.copy(into: directory())
        XCTAssertEqual(try DocumentMarkdown.convert(copy.url, title: ""), "原文件")
    }
    #endif

    // DocumentSession belongs to the app target, outside ToolboxCore.
    #if canImport(iToolbox)
    @MainActor
    func testRepeatedPickerBatchesReserveNamesAlreadyInComposer() async throws {
        let session = DocumentSession()
        defer { session.finish() }
        for (index, name) in ["报告.txt", "报告 (2).txt", "报告.TXT"].enumerated() {
            let source = try directory().appendingPathComponent(name)
            try Data("\(index)".utf8).write(to: source)
            session.receive([.picked(source, format: .localFiles)])
            await session.work?.value
            XCTAssertNil(session.failure)
        }
        XCTAssertEqual(session.files.map(\.lastPathComponent), ["报告.txt", "报告 (2).txt", "报告 (3).TXT"])
        XCTAssertEqual(try session.files.map { try String(contentsOf: $0, encoding: .utf8) }, ["0", "1", "2"])
    }

    func testFailedBatchRemovesOnlyItsPrivateCopies() async throws {
        let folder = try directory()
        let existing = folder.appendingPathComponent("已有.txt")
        try Data("保留".utf8).write(to: existing)
        let invalid = try directory().appendingPathComponent("名称:无效.txt")
        try Data("无效".utf8).write(to: invalid)
        let items = [existing, invalid].map { ImportItem.picked($0, format: .localFiles) }
        do {
            _ = try await DocumentSession.stage(items, in: folder, progress: Progress(totalUnitCount: 2))
            XCTFail("应拒绝无法在工坊中使用的名称")
        } catch let error as ImportFailure {
            XCTAssertTrue(error.localizedDescription.contains(invalid.lastPathComponent))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [existing.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: existing), Data("保留".utf8))
    }
    #endif
}
