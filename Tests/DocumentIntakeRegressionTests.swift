import Foundation
import XCTest
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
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
        // The fixture below lives under tmp. Also exercise the lexical
        // classifier on a path outside all of our own temporary roots.
        let alias = URL(fileURLWithPath: "/host/tech.itoolbox.dev-Inbox/folder/report.txt", isDirectory: false)
        XCTAssertTrue(ImportItem.hasInboxComponent(alias))
        for path in ["/host/OtherInbox/a.txt", "/host/foo-Inbox-old/a.txt", "/host/file-Inbox"] {
            XCTAssertFalse(ImportItem.hasInboxComponent(URL(fileURLWithPath: path, isDirectory: false)))
        }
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
            items.append(ImportItem.document(source, format: .documents))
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

    func testTemporarySelectionsKeepEveryHandleThroughTheLastPage() async throws {
        // The soft limit differs on macOS and in the simulator. Leave a few
        // additional slots on constrained runners for XCTest's own logging.
        let capacity = ImportItem.captureCapacity(upTo: 500)
        let maximum = capacity == 500 ? 500 : capacity - 8
        guard maximum >= 65 else { throw XCTSkip("Fewer than 65 free file handles") }
        for count in Set([65, min(100, maximum), maximum]).sorted() {
            let folder = try directory()
            let output = try directory()
            let urls = try (1...count).map { number in
                let file = folder.appendingPathComponent("page-\(number).txt")
                try Data("\(number)".utf8).write(to: file)
                return file
            }
            let grant = count == 65 ? nil : FilteredFolder(url: folder)
            let items = ImportItem.documents(urls, format: .localFiles, in: grant)
            XCTAssertEqual(items.count, count)
            for url in urls { try FileManager.default.removeItem(at: url) }
            // The former overflow path must neither fail on unlink nor
            // substitute new bytes if the same name reappears.
            try Data("replacement".utf8).write(to: urls[64])
            for (index, item) in items.enumerated() {
                let copy = try await item.copy(into: output)
                XCTAssertEqual(copy.name, urls[index].lastPathComponent)
                XCTAssertEqual(try Data(contentsOf: copy.url), Data("\(index + 1)".utf8))
            }
        }
    }

    func testOverBudgetFailsBeforeAnyCopiesAndReleasesTheBatch() async throws {
        let source = try directory().appendingPathComponent("selected.txt")
        try Data([1]).write(to: source)
        let output = try directory()
        let urls = Array(repeating: source, count: 501)
        let batch = ImportItem.documents(urls, format: .localFiles)
        XCTAssertEqual(batch.count, urls.count)
        for item in [try XCTUnwrap(batch.first), try XCTUnwrap(batch.last)] {
            do {
                _ = try await item.copy(into: output)
                XCTFail("A partial batch was accepted")
            } catch let error as ImportFailure {
                XCTAssertTrue(error.localizedDescription.contains("501"))
                XCTAssertTrue(error.localizedDescription.contains("分批"))
            }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        let retry = try XCTUnwrap(ImportItem.documents([source], format: .localFiles).first)
        let copy = try await retry.copy(into: output)
        XCTAssertEqual(try Data(contentsOf: copy.url), Data([1]))
    }

    func testDriveRetainsFirstFailureAndDoesNotImportLaterOccupant() async throws {
        let folder = try directory()
        let missing = folder.appendingPathComponent("same.txt")
        let large = folder.appendingPathComponent("large.bin")
        try Data().write(to: large)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(DriveRequest.fileLimit + 1))
        try handle.close()
        let original = ImportItem.documents([missing, large], format: .drive)
        try FileManager.default.removeItem(at: large)
        for url in [missing, large] { try Data("replacement".utf8).write(to: url) }
        let result = await DriveImportBatch.prepare(original, existing: []) { _, _ in }
        XCTAssertTrue(result.files.isEmpty)
        XCTAssertEqual(result.failures.count, 2)
        XCTAssertTrue(result.failures.first?.contains(ImportFailure.unavailable.localizedDescription) == true)
        XCTAssertTrue(result.failures.last?.contains("64 MB") == true)
        let retry = try await DriveFile.selected(.document(missing, format: .drive))
        XCTAssertEqual(try Data(contentsOf: retry.url), Data("replacement".utf8))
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
        // The explicit deferred-read API still needs an identity check.
        // Temporary picker batches are tested separately with pinned handles.
        let item = ImportItem.picked(source, format: .localFiles, captureNow: false)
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
    func testPastePrefersExactSuffixThenConformingSubtypeOverPreview() throws {
        let name = URL(fileURLWithPath: "report.txt", isDirectory: false)
        let exact = try XCTUnwrap(UTType(filenameExtension: "txt"))
        for format in [ImportFormat.documents, .drive] {
            XCTAssertEqual(ImportItem.pasteRepresentation([.pdf, .utf8PlainText, exact], named: name, format: format), exact)
            XCTAssertEqual(ImportItem.pasteRepresentation([.pdf, .utf8PlainText], named: name, format: format), .utf8PlainText)
            XCTAssertNil(ImportItem.pasteRepresentation([.pdf], named: name, format: format))
        }
    }

    func testProviderOrderDoesNotChangeDriveBytesOrNotesDecoder() async throws {
        let root = try directory()
        let text = root.appendingPathComponent("body.txt")
        let preview = root.appendingPathComponent("preview.pdf")
        let data = Data("保留 UTF-8 原文".utf8)
        try data.write(to: text)
        try Data("%PDF-1.7\npreview".utf8).write(to: preview)
        for previewFirst in [true, false] {
            for format in [ImportFormat.documents, .drive] {
                let provider = NSItemProvider()
                provider.suggestedName = "报告.TXT"
                let types: [UTType] = previewFirst ? [.pdf, .utf8PlainText] : [.utf8PlainText, .pdf]
                for type in types {
                    let file = type == .pdf ? preview : text
                    provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [],
                                                        visibility: .all) { send in
                        send(file, false, nil)
                        return nil
                    }
                }
                let item = ImportItem.pasted(provider, format: format)
                if format == .drive {
                    let selected = try await DriveFile.selected(item)
                    XCTAssertEqual(selected.name, "报告.TXT")
                    XCTAssertEqual(try Data(contentsOf: selected.url), data)
                } else {
                    let copy = try await item.copy(into: directory())
                    XCTAssertEqual(copy.name, "报告.TXT")
                    XCTAssertEqual(copy.url.pathExtension, "txt")
                    XCTAssertEqual(try DocumentMarkdown.convert(copy.url, title: ""), "保留 UTF-8 原文")
                }
            }
        }
    }

    func testDriveRefusesUnrelatedRepresentationInsteadOfRelabelingIt() async throws {
        let provider = NSItemProvider()
        provider.suggestedName = "Original.pdf"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { send in
            send(Data("preview only".utf8), nil)
            return nil
        }
        let result = await DriveImportBatch.prepare([.pasted(provider, format: .drive)], existing: []) { _, _ in }
        XCTAssertTrue(result.files.isEmpty)
        XCTAssertTrue(result.issue?.contains("扩展名不符") == true)
    }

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
