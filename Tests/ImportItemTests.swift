import Foundation
import XCTest
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
@testable import ToolboxCore

final class ImportItemTests: XCTestCase {
    func testInboxComponentOutsideTempRoots() {
        for name in ["Inbox", "LiveContainer-Inbox", "Archive", "OtherInbox", "Inbox.pdf"] {
            let file = URL(fileURLWithPath: "/provider/guest/\(name)/file.pdf")
            XCTAssertEqual(ImportItem.hasInboxComponent(file), ["Inbox", "LiveContainer-Inbox"].contains(name))
        }
    }

    func testOnlyAnUnansweredFileRequestChangesTheNextTransfer() {
        var picker = PickerTransfer()
        for format in [ImportFormat.pdf, .documents, .subtitles, .drive, .zemax, .codeV, .cad] {
            XCTAssertTrue(picker.begin(format, folder: false))
            XCTAssertFalse(picker.begin(format, folder: false))
            XCTAssertTrue(picker.begin(format, folder: false))
            picker.finish(receivedURL: true)
            XCTAssertTrue(picker.begin(format, folder: false))
        }
        XCTAssertFalse(picker.begin(.cad, folder: true))
        XCTAssertTrue(picker.begin(.cad, folder: false))
        XCTAssertTrue(picker.begin(.documents, folder: false))
        XCTAssertFalse(picker.begin(.documents, folder: true))
        XCTAssertTrue(picker.begin(.documents, folder: false))
        XCTAssertFalse(picker.begin(.movies, folder: false))
        XCTAssertFalse(picker.begin(.movies, folder: false))
    }

    func testPickerCopyPolicyForEachTool() {
        for format in [ImportFormat.pdf, .documents, .subtitles, .drive, .cad, .zemax, .codeV] {
            XCTAssertTrue(format.supportsDocumentCopy)
        }
        for format in [ImportFormat.audiovisual, .images, .movies, .whisperModel] {
            XCTAssertFalse(format.supportsDocumentCopy)
        }
    }

    func testVisibleConfirmationAndSingleSelection() {
        for format in [ImportFormat.pdf, .drive, .documents, .cad, .zemax, .codeV, .whisperModel, .subtitles,
                       .localFiles, .zipArchive, .tableSources] {
            for copy in [false, true] {
                XCTAssertFalse(format.showsOpenButton(folder: true, multiple: true, singleTap: false, copying: copy))
                XCTAssertFalse(format.showsOpenButton(folder: false, multiple: true, singleTap: true, copying: copy))
                let confirm = format == .pdf || format == .documents
                XCTAssertEqual(format.showsOpenButton(folder: false, multiple: false, singleTap: false, copying: copy),
                               confirm)
                XCTAssertEqual(format.showsOpenButton(folder: false, multiple: false, singleTap: false, copying: copy,
                                                      noteOpening: .tap), format == .pdf || (format == .documents && !copy))
                XCTAssertTrue(format.showsOpenButton(folder: false, multiple: true, singleTap: false, copying: copy))
            }
        }
    }

    func testDefaultNoteConfirmationDoesNotChangeFileAccessOrOtherTools() throws {
        XCTAssertEqual(NoteDocumentOpening.initial, .confirm)
        for opening in NoteDocumentOpening.allCases {
            var transfer = PickerTransfer()
            for (copyExpected, delivered) in [(true, false), (false, true), (true, true)] {
                XCTAssertEqual(transfer.needsAlternateRead(for: .documents), !copyExpected)
                let copy = transfer.begin(.documents, folder: false)
                XCTAssertEqual(copy, copyExpected)
                XCTAssertEqual(ImportFormat.documents.showsOpenButton(
                    folder: false, multiple: false, singleTap: false, copying: copy, noteOpening: opening),
                               opening == .confirm || !copy)
                XCTAssertFalse(ImportFormat.documents.showsOpenButton(
                    folder: true, multiple: false, singleTap: false, copying: copy, noteOpening: opening))
                XCTAssertFalse(ImportFormat.documents.showsOpenButton(
                    folder: false, multiple: false, singleTap: true, copying: copy, noteOpening: opening))
                XCTAssertFalse(transfer.needsAlternateRead(for: .pdf))
                transfer.finish(receivedURL: delivered)
            }
            XCTAssertFalse(transfer.needsAlternateRead(for: .documents))
            XCTAssertTrue(transfer.begin(.documents, folder: false))
            let old = try XCTUnwrap(transfer.finish(receivedURL: true))
            old.markFailed()
            XCTAssertTrue(transfer.needsAlternateRead(for: .documents))
            XCTAssertFalse(transfer.begin(.documents, folder: false))
            transfer.finish(receivedURL: true)
            old.markFailed()
            XCTAssertFalse(transfer.needsAlternateRead(for: .documents))
        }
    }

    func testDismissingAStalledCopyAllowsExplicitReadOnlyRetryAndResetsOnSuccess() {
        var transfer = PickerTransfer()
        for format in [ImportFormat.drive, .pdf, .documents] {
            XCTAssertTrue(transfer.begin(format, folder: false))
            transfer.finish(receivedURL: false)
            XCTAssertFalse(transfer.begin(format, folder: false))
            transfer.finish(receivedURL: false)
            XCTAssertTrue(transfer.begin(format, folder: false))
            transfer.finish(receivedURL: true)
            XCTAssertTrue(transfer.begin(format, folder: false))
        }
    }

    func testUnansweredNotesDoesNotAffectAnotherToolOrFolder() {
        var transfer = PickerTransfer()
        XCTAssertTrue(transfer.begin(.documents, folder: false))
        transfer.finish(receivedURL: false)
        XCTAssertTrue(transfer.begin(.pdf, folder: false))
        transfer.finish(receivedURL: false)
        XCTAssertFalse(transfer.begin(.pdf, folder: true))
        XCTAssertTrue(transfer.begin(.pdf, folder: false))
    }

    func testNotesSingleCopyThenConfirmedReadOnlyOnExplicitReopen() {
        var transfer = PickerTransfer()
        func choose(expectCopy: Bool, line: UInt = #line) {
            for _ in 0..<2 {
                XCTAssertEqual(transfer.needsAlternateRead(for: .documents), !expectCopy, line: line)
                XCTAssertFalse(ImportFormat.documents.showsOpenButton(
                    folder: true, multiple: false, singleTap: false, copying: expectCopy, noteOpening: .tap), line: line)
            }
            let copy = transfer.begin(.documents, folder: false)
            XCTAssertEqual(copy, expectCopy, line: line)
            let confirm = ImportFormat.documents.showsOpenButton(
                folder: false, multiple: false, singleTap: false, copying: copy, noteOpening: .tap)
            XCTAssertEqual(confirm, !expectCopy, line: line)
        }
        choose(expectCopy: true)
        transfer.finish(receivedURL: false)
        choose(expectCopy: false)
        transfer.finish(receivedURL: true)
        choose(expectCopy: true)
        transfer.finish(receivedURL: true)
        choose(expectCopy: true)
        XCTAssertFalse(transfer.begin(.documents, folder: true))
        choose(expectCopy: true)
        XCTAssertTrue(transfer.begin(.pdf, folder: false))
        choose(expectCopy: true)
        choose(expectCopy: false)
        choose(expectCopy: true)
    }

    func testWorkshopFilterDoesNotApplyDriveRestrictions() {
        let archive = URL(fileURLWithPath: "/tmp/sample.ZIP")
        let plain = URL(fileURLWithPath: "/tmp/notes")
        XCTAssertTrue(ImportFormat.zipArchive.accepts(archive))
        XCTAssertFalse(ImportFormat.zipArchive.accepts(plain))
        XCTAssertTrue(ImportFormat.localFiles.accepts(plain))
        XCTAssertFalse(ImportFormat.localFiles.accepts(plain.appendingPathComponent("folder", isDirectory: true)))
        XCTAssertNil(ImportFormat.localFiles.megabyteLimit(for: plain))
    }

    func testNotesKeepTemporarySuffixRecoveryForCopyOnlyHosts() async throws {
        let folder = try temporaryFolder()
        for name in ["外部副本.TXT", "笔记.docx", "扫描.pdf"] {
            let source = folder.appendingPathComponent(name + ".tmp")
            let bytes = Data((name.hasSuffix(".pdf") ? "%PDF-1.7\n" : "只读文档").utf8)
            try bytes.write(to: source)
            let file = ImportItem.picked(source, format: .documents)
            let copy = try await file.copy(into: folder)
            XCTAssertEqual(copy.name, name)
            XCTAssertNotEqual(copy.url, source)
            XCTAssertEqual(try Data(contentsOf: copy.url), bytes)
            XCTAssertEqual(try Data(contentsOf: source), bytes)
        }
        XCTAssertThrowsError(try ImportFormat.documents.importName(for: folder.appendingPathComponent("数据.seq.tmp")))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testPickerFileCanDisappearBeforeWorkerAndStillConvert() async throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("中文 纪要 01.TXT")
        try Data("第一行\n第二行".utf8).write(to: url)
        let item = ImportItem.picked(url, format: .documents)
        try FileManager.default.removeItem(at: url)
        try Data("已被替换".utf8).write(to: url)
        let copy = try await item.copy(into: folder)
        XCTAssertEqual(copy.name, "中文 纪要 01.TXT")
        XCTAssertEqual(copy.url.pathExtension, "txt")
        XCTAssertEqual(try DocumentMarkdown.convert(copy.url, title: "标题"), "# 标题\n\n第一行\n第二行")
        XCTAssertEqual(try Data(contentsOf: url), Data("已被替换".utf8))
    }

    func testDriveUsesTheSameScopedCopyAndNeverSharesSource() async throws {
        let folder = try temporaryFolder()
        for name in ["计划", "中英文资料.RTF", "空文件"] {
            let source = folder.appendingPathComponent(name)
            let data = name == "空文件" ? Data() : Data(repeating: 42, count: 1_100_007)
            try data.write(to: source)
            let item = ImportItem.picked(source, format: .drive)
            try FileManager.default.removeItem(at: source)
            let file = try await DriveFile.selected(item)
            XCTAssertEqual(file.name, name)
            XCTAssertEqual(file.size, data.count)
            XCTAssertNotEqual(file.url, source)
            XCTAssertEqual(try Data(contentsOf: file.url), data)
        }
        let huge = folder.appendingPathComponent("huge.bin")
        try Data().write(to: huge)
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(DriveRequest.fileLimit + 1))
        try handle.close()
        XCTAssertThrowsError(try OpenedImport(huge, format: .drive))
        XCTAssertFalse(ImportFormat.drive.accepts(folder.appendingPathComponent(".hidden")))
        XCTAssertFalse(ImportFormat.drive.accepts(folder.appendingPathComponent("bad|name")))
    }

    func testGrowingFileIsNotReportedAsComplete() throws {
        let folder = try temporaryFolder()
        let source = folder.appendingPathComponent("one.txt")
        try Data([1]).write(to: source)
        let input = try OpenedImport(source, format: .drive)
        let handle = try FileHandle(forWritingTo: source)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([2]))
        try handle.close()
        XCTAssertThrowsError(try input.copy(into: folder))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["one.txt"])
    }

    func testProviderTypeAndNameAreRetainedWithoutUsingExternalPath() throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("provider.tmp")
        try Data("# 新笔记".utf8).write(to: url)
        let opened = try OpenedImport(url, format: .documents, suggestedName: "../../标题.MD")
        let copy = try opened.copy(into: folder)
        XCTAssertEqual(opened.name, "标题.MD")
        XCTAssertEqual(copy.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(try DocumentMarkdown.convert(copy, title: "标题"), "# 新笔记")
    }

    func testMultipleChunksAndSameNameNeverOverwrite() async throws {
        let folder = try temporaryFolder()
        let source = folder.appendingPathComponent("书.pdf")
        let bytes = Data(repeating: 0x41, count: 1_048_579)
        try bytes.write(to: source)
        let first = try await ImportItem.picked(source, format: .pdf).copy(into: folder)
        let second = try await ImportItem.picked(source, format: .pdf, captureNow: false).copy(into: folder)
        XCTAssertEqual(try Data(contentsOf: first.url), bytes)
        XCTAssertEqual(try Data(contentsOf: second.url), bytes)
        XCTAssertNotEqual(first.url, second.url)
        XCTAssertNotEqual(first.url, source)
    }

    func testRejectWrongTypesFoldersEmptyMissingAndSymlink() throws {
        let folder = try temporaryFolder()
        let raw = folder.appendingPathComponent("raw.txt")
        let shortcut = folder.appendingPathComponent("shortcut.pdf")
        let empty = folder.appendingPathComponent("empty.pdf")
        try Data([1]).write(to: raw)
        try Data().write(to: empty)
        try FileManager.default.createSymbolicLink(at: shortcut, withDestinationURL: raw)
        for url in [raw, shortcut, empty, folder, folder.appendingPathComponent("missing.pdf"),
                    try XCTUnwrap(URL(string: "https://example.invalid/private.pdf"))] {
            XCTAssertThrowsError(try OpenedImport(url, format: .pdf))
        }
        XCTAssertThrowsError(try ImportFormat.documents.validate(folder.appendingPathComponent("旧文件.DOC"))) {
            XCTAssertTrue($0.localizedDescription.contains("另存为 DOCX"))
        }
        XCTAssertThrowsError(try ImportFormat.subtitles.validate(raw))
        XCTAssertThrowsError(try ImportFormat.documents.validate(folder.appendingPathComponent("speaker.mp3")))
        XCTAssertTrue(ImportFormat.subtitles.accepts(folder.appendingPathComponent("中文.VTT")))
        for ext in ["txt", "csv", "tsv", "docx", "markdown", "json", "pdf", "md"] {
            XCTAssertTrue(ImportFormat.documents.accepts(folder.appendingPathComponent("资料." + ext)))
        }
    }

    func testRejectLargeTextBeforeCopyingAndCleanTruncatedCopy() throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("大文件.txt")
        try Data(repeating: 97, count: 4 * 1_048_576 + 1).write(to: file)
        XCTAssertThrowsError(try OpenedImport(file, format: .documents)) {
            XCTAssertTrue($0.localizedDescription.contains("4 MB"))
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 100)
        let input = try OpenedImport(file, format: .documents)
        try handle.truncate(atOffset: 10)
        XCTAssertThrowsError(try input.copy(into: folder))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["大文件.txt"])
    }

    func testCancelBeforeTransferLeavesNoOutput() async throws {
        let folder = try temporaryFolder()
        let source = folder.appendingPathComponent("test.pdf")
        try Data([1]).write(to: source)
        let input = ImportItem.picked(source, format: .pdf)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await input.copy(into: folder)
        }
        do {
            _ = try await task.value
            XCTFail("取消后不应写入")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["test.pdf"])
    }

    #if canImport(UniformTypeIdentifiers)
    func testLargeHostBatchKeepsTemporaryCopiesOpen() async throws {
        let folder = try temporaryFolder()
        let files = try (1...32).map { index in
            let file = folder.appendingPathComponent("第\(index)份.txt")
            try Data("\(index)".utf8).write(to: file)
            return file
        }
        let batch = ImportItem.documents(files, format: .documents)
        for file in files { try FileManager.default.removeItem(at: file) }
        for (index, item) in batch.enumerated() {
            let result = try await item.copy(into: folder)
            XCTAssertEqual(result.name, files[index].lastPathComponent)
            XCTAssertEqual(try Data(contentsOf: result.url), Data("\(index + 1)".utf8))
        }
    }

    func testHostCopySurvivesRemovalAfterDelegation() async throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("文稿.txt")
        try Data("正确正文".utf8).write(to: url)
        let item = ImportItem.document(url, format: .documents)
        try FileManager.default.removeItem(at: url)
        let copy = try await item.copy(into: folder)
        XCTAssertEqual(try Data(contentsOf: copy.url), Data("正确正文".utf8))
    }

    func testGuestInboxCopyIsCapturedBeforeTheProviderUnlinksIt() async throws {
        let root = try temporaryFolder()
        let inbox = root.appendingPathComponent("LiveContainer-Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: false)
        let url = inbox.appendingPathComponent("云盘副本.pdf")
        let bytes = Data("%PDF-1.7\n1 0 obj<<>>endobj\n".utf8)
        try bytes.write(to: url)
        let item = ImportItem.document(url, format: .pdf)
        try FileManager.default.removeItem(at: url)
        let copy = try await item.copy(into: root)
        XCTAssertEqual(copy.name, "云盘副本.pdf")
        XCTAssertEqual(try Data(contentsOf: copy.url), bytes)
    }

    func testSystemPickerFormatsAndFolderTransfer() async throws {
        XCTAssertEqual(ImportFormat.pdf.contentTypes, [.pdf])
        XCTAssertFalse(ImportFormat.documents.contentTypes.contains(.data))
        XCTAssertFalse(ImportFormat.documents.contentTypes.contains(.item))
        XCTAssertTrue(ImportFormat.documents.contentTypes.contains(try XCTUnwrap(UTType(filenameExtension: "docx"))))
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("本机.txt")
        try Data("一段正文".utf8).write(to: url)
        let item = ImportItem.selected(url, in: FilteredFolder(url: folder), format: .documents)
        let copy = try await item.copy(into: temporaryFolder())
        XCTAssertEqual(copy.name, "本机.txt")
        XCTAssertEqual(try Data(contentsOf: copy.url), Data("一段正文".utf8))
    }

    func testProviderRequestsFileAndKeepsCorrectRepresentation() async throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("临时.pdf")
        let file = Data("PDF representation".utf8)
        try file.write(to: url)
        let provider = NSItemProvider()
        provider.suggestedName = "我的笔记.pdf"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { put in
            put(Data("plain text".utf8), nil)
            return nil
        }
        provider.registerFileRepresentation(forTypeIdentifier: UTType.pdf.identifier, fileOptions: [],
                                            visibility: .all) { put in
            put(url, false, nil)
            return nil
        }
        let item = ImportItem.pasted(provider, format: .documents)
        let result = try await item.copy(into: temporaryFolder())
        XCTAssertEqual(result.name, "我的笔记.pdf")
        XCTAssertEqual(try Data(contentsOf: result.url), file)
    }

    func testPastedURLIsNotUsedAsAFilePath() async throws {
        let folder = try temporaryFolder()
        let source = folder.appendingPathComponent("private.pdf")
        try Data([1]).write(to: source)
        let provider = NSItemProvider(object: source as NSURL)
        let item = ImportItem.pasted(provider, format: .pdf)
        do {
            _ = try await item.copy(into: folder)
            XCTFail("不应根据粘贴的路径读取文件")
        } catch { XCTAssertTrue(error is ImportFailure) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["private.pdf"])
    }
    #endif
}
