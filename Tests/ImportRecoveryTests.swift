import Foundation
import XCTest
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
@testable import ToolboxCore

final class ImportRecoveryTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testLostTemporaryURLRequiresANewSelectionAndSwitchesModeOnce() async throws {
        for format in [ImportFormat.documents, .pdf, .drive] {
            var transfer = PickerTransfer()
            let firstCopy = format != .documents
            let output = try directory()
            let inbox = try directory().appendingPathComponent("guest-Inbox", isDirectory: true)
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: false)
            let source = inbox.appendingPathComponent("同名.pdf")
            XCTAssertEqual(transfer.begin(format, folder: false), firstCopy)
            let lost = try XCTUnwrap(transfer.capture([source], format: format).first)
            let replacement = Data("%PDF-1.7\nsecond selection".utf8)
            try replacement.write(to: source)
            do {
                _ = try await lost.copy(into: output)
                XCTFail("The failed selection reopened a different file")
            } catch ImportFailure.unavailable {}
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)

            XCTAssertEqual(transfer.begin(format, folder: false), !firstCopy)
            let retry = try XCTUnwrap(transfer.capture([source], format: format).first)
            try FileManager.default.removeItem(at: source)
            let copy = try await retry.copy(into: output)
            XCTAssertEqual(try Data(contentsOf: copy.url), replacement)
            XCTAssertEqual(transfer.begin(format, folder: false), firstCopy)
            _ = transfer.capture([source], format: format)
            XCTAssertEqual(transfer.begin(format, folder: false), !firstCopy)
            _ = transfer.capture([source], format: format)
            XCTAssertEqual(transfer.begin(format, folder: false), firstCopy)
        }
    }

    func testMixedDriveCaptureKeepsGoodFileAndAllowsExplicitRetryForLostOne() async throws {
        let root = try directory()
        let missing = root.appendingPathComponent("missing.bin")
        let good = root.appendingPathComponent("保留.bin")
        try Data([42]).write(to: good)
        var transfer = PickerTransfer()
        XCTAssertTrue(transfer.begin(.drive, folder: false))
        let items = transfer.capture([good, missing], format: .drive)
        try FileManager.default.removeItem(at: good)
        try Data([99]).write(to: missing)
        let batch = await DriveImportBatch.prepare(items, existing: []) { _, _ in }
        XCTAssertEqual(batch.files.map(\.name), ["保留.bin"])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(batch.files.first).url), Data([42]))
        XCTAssertEqual(batch.failures.count, 1)
        XCTAssertTrue(batch.issue?.contains("missing.bin") == true)
        XCTAssertFalse(transfer.begin(.drive, folder: false))
    }

    func testSuccessfulCaptureAndPolicyFailuresKeepTheInitialMode() throws {
        let root = try directory()
        let text = root.appendingPathComponent("正文.txt")
        try Data("正文".utf8).write(to: text)
        var transfer = PickerTransfer()
        for urls in [[text], [root.appendingPathComponent("错误.seq.tmp")], Array(repeating: text, count: 501)] {
            XCTAssertFalse(transfer.begin(.documents, folder: false))
            let items = transfer.capture(urls, format: .documents)
            XCTAssertEqual(items.count, urls.count)
        }
        XCTAssertFalse(transfer.begin(.documents, folder: false))
    }

    func testEmptyPlaceholderCanSwitchTransferButDriveStillAllowsEmptyFiles() async throws {
        let source = try directory().appendingPathComponent("空白.txt")
        let output = try directory()
        try Data().write(to: source)
        var picker = PickerTransfer()
        XCTAssertFalse(picker.begin(.documents, folder: false))
        let note = try XCTUnwrap(picker.capture([source], format: .documents).first)
        do {
            _ = try await note.copy(into: output)
            XCTFail("A zero-length note was accepted")
        } catch ImportFailure.empty {}
        XCTAssertTrue(picker.begin(.documents, folder: false))
        XCTAssertTrue(picker.begin(.drive, folder: false))
        let item = try XCTUnwrap(picker.capture([source], format: .drive).first)
        let file = try await DriveFile.selected(item)
        XCTAssertEqual(file.size, 0)
        XCTAssertTrue(picker.begin(.drive, folder: false))
    }

    func testLostReadAfterCaptureChangesOnlyTheNextExplicitSelection() async throws {
        let root = try directory()
        let output = try directory()
        for format in [ImportFormat.documents, .pdf, .drive] {
            let file = root.appendingPathComponent("same.pdf")
            let data = Data("%PDF-1.7\noriginal".utf8)
            try data.write(to: file)
            var picker = PickerTransfer()
            let initial = format != .documents
            XCTAssertEqual(picker.begin(format, folder: false), initial)
            let selected = try XCTUnwrap(picker.capture([file], format: format).first)
            // Truncate the pinned inode after the delegate has returned a usable URL.
            let writer = try FileHandle(forWritingTo: file)
            try writer.truncate(atOffset: 0)
            try writer.close()
            do {
                _ = try await selected.copy(into: output)
                XCTFail("A failed read was committed")
            } catch ImportFailure.unavailable {}
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
            try data.write(to: file)
            XCTAssertEqual(picker.begin(format, folder: false), !initial)
            let retry = try XCTUnwrap(picker.capture([file], format: format).first)
            let copy = try await retry.copy(into: output)
            XCTAssertEqual(try Data(contentsOf: copy.url), data)
            try FileManager.default.removeItem(at: copy.url)
            XCTAssertEqual(picker.begin(format, folder: false), initial)
        }
    }

    func testOneFailedReadInAMixedBatchSurvivesASuccessfulSibling() async throws {
        let root = try directory()
        let files = ["one.pdf", "two.pdf"].map { root.appendingPathComponent($0) }
        for file in files { try Data("%PDF-1.7\n".utf8).write(to: file) }
        var picker = PickerTransfer()
        XCTAssertTrue(picker.begin(.pdf, folder: false))
        let items = picker.capture(files, format: .pdf)
        let writer = try FileHandle(forWritingTo: files[0])
        try writer.truncate(atOffset: 0)
        try writer.close()
        do {
            _ = try await items[0].copy(into: root)
            XCTFail("Read a truncated document")
        } catch ImportFailure.unavailable {}
        let success = try await items[1].copy(into: root)
        XCTAssertEqual(try Data(contentsOf: success.url), try Data(contentsOf: files[1]))
        XCTAssertFalse(picker.begin(.pdf, folder: false))
        XCTAssertTrue(picker.begin(.pdf, folder: false))
    }

    func testLateReadFailureDoesNotChangeANewerSelection() async throws {
        let root = try directory()
        let old = root.appendingPathComponent("old.txt")
        let fresh = root.appendingPathComponent("fresh.txt")
        try Data([1]).write(to: old)
        try Data([2]).write(to: fresh)
        var picker = PickerTransfer()
        XCTAssertFalse(picker.begin(.documents, folder: false))
        let first = try XCTUnwrap(picker.capture([old], format: .documents).first)
        XCTAssertFalse(picker.begin(.documents, folder: false))
        let second = try XCTUnwrap(picker.capture([fresh], format: .documents).first)
        let writer = try FileHandle(forWritingTo: old)
        try writer.truncate(atOffset: 0)
        try writer.close()
        do {
            _ = try await first.copy(into: root)
            XCTFail("Expected the first read to fail")
        } catch ImportFailure.unavailable {}
        let copy = try await second.copy(into: root)
        XCTAssertEqual(try Data(contentsOf: copy.url), Data([2]))
        XCTAssertFalse(picker.begin(.documents, folder: false))
    }

    func testCancellationValidationAndLocalWriteFailuresKeepNotesSingleTap() async throws {
        let root = try directory()
        let source = root.appendingPathComponent("test.txt")
        try Data("short text".utf8).write(to: source)
        let anonymous = root.appendingPathComponent("anonymous.tmp")
        try Data("unknown".utf8).write(to: anonymous)
        var picker = PickerTransfer()
        func select(_ file: URL) throws -> ImportItem {
            XCTAssertFalse(picker.begin(.documents, folder: false))
            return try XCTUnwrap(picker.capture([file], format: .documents).first)
        }
        let badFormat = try select(anonymous)
        do {
            _ = try await badFormat.copy(into: root)
            XCTFail("An anonymous text file was accepted")
        } catch ImportFailure.message(let reason) {
            XCTAssertTrue(reason.contains("原扩展名"))
        }
        let badDestination = try select(source)
        do {
            _ = try await badDestination.copy(into: source)
            XCTFail("A regular file is not an output directory")
        } catch ImportFailure.writing {}
        let cancelled = try select(source)
        do {
            _ = try await Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await cancelled.copy(into: root)
            }.value
            XCTFail("Cancelled import returned a file")
        } catch is CancellationError {}
        let changed = try select(source)
        let writer = try FileHandle(forWritingTo: source)
        try writer.seekToEnd()
        try writer.write(contentsOf: Data([1]))
        try writer.close()
        do {
            _ = try await changed.copy(into: root)
            XCTFail("An extended file was accepted")
        } catch ImportFailure.message(let reason) {
            XCTAssertTrue(reason.contains("更改"))
        }
        XCTAssertFalse(picker.begin(.documents, folder: false))
    }

    func testAnonymousWordUsesOnlyPinnedBytesAndConvertsUnderRecoveredName() async throws {
        let root = try directory()
        let output = try directory()
        for suffix in ["", ".tmp", ".TeMp"] {
            let source = root.appendingPathComponent("海岸记录" + suffix)
            try WordDocument.write(to: source) { try $0.append(text: "潮位 123") }
            let original = try Data(contentsOf: source)
            XCTAssertTrue(try FilteredFolder(url: root).files(matching: .documents).isEmpty)
            let note = ImportItem.document(source, format: .documents)
            let pdf = ImportItem.document(source, format: .pdf)
            try FileManager.default.removeItem(at: source)
            try Data("%PDF-1.7\n".utf8).write(to: source)
            let copy = try await note.copy(into: output)
            XCTAssertEqual(copy.name, "海岸记录.docx")
            XCTAssertEqual(copy.url.pathExtension, "docx")
            XCTAssertEqual(try Data(contentsOf: copy.url), original)
            XCTAssertTrue(try DocumentMarkdown.convert(copy.url, title: "").contains("潮位 123"))
            do {
                _ = try await pdf.copy(into: output)
                XCTFail("The PDF-only tool accepted a ZIP")
            } catch let error as ImportFailure {
                XCTAssertTrue(error.localizedDescription.contains("PDF 文件头"))
            }
            try FileManager.default.removeItem(at: source)
        }
    }

    #if canImport(Compression) && os(macOS)
    // The published sample uses DEFLATE for both package manifests.
    func testCoordinatedAnonymousDocumentPreservesTheSelectedNameAndChecksRealWordPackage() async throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/ImportCheck.zip")
        let word = try OfficeText.archiveMember(Data(contentsOf: kit), name: "03-Word.docx")
        let source = try directory().appendingPathComponent("观察.tmp")
        try word.write(to: source)
        let item = ImportItem.inPlace(source, access: FileAccess(url: source), format: .documents)
        let copy = try await item.copy(into: directory())
        XCTAssertEqual(copy.name, "观察.docx")
        XCTAssertEqual(try Data(contentsOf: copy.url), word)
        XCTAssertTrue(try DocumentMarkdown.convert(copy.url, title: "").contains("海岸观察记录"))
    }
    #endif

    func testUnknownTextBinaryAndFalsePDFGiveActionableFailureWithoutACopy() throws {
        let source = try directory().appendingPathComponent("匿名.tmp")
        let output = try directory()
        for sample in [Data("看起来像 TXT".utf8), Data([0, 255, 128]), Data("%PDF-fake".utf8),
                       Data("prefix %PDF-1.7".utf8), Data("%PDF-9.9".utf8)] {
            try sample.write(to: source)
            XCTAssertThrowsError(try OpenedImport(source, format: .documents).copy(into: output)) {
                XCTAssertTrue($0.localizedDescription.contains("原扩展名"))
                XCTAssertTrue($0.localizedDescription.contains(".txt"))
                XCTAssertTrue($0.localizedDescription.contains("重新选择"))
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        }
        try Data("有明确扩展名".utf8).write(to: source)
        let named = try OpenedImport(source, format: .documents, suggestedName: "记录.TXT.tmp")
        let text = try named.copy(into: output)
        XCTAssertEqual(try DocumentMarkdown.convert(text, title: ""), "有明确扩展名")
    }

    func testRecoveryCannotOverrideExplicitExtensionOrExceedWordLimit() throws {
        let source = try directory().appendingPathComponent("未知.temp")
        let output = try directory()
        try WordDocument.write(to: source) { try $0.append(text: "测试") }
        for name in ["报告.zip", "报告.docm.tmp", "报告.doc.temp", "报告.bin.tmp", "报告.tmp.temp", "报告.pdf.tmp"] {
            XCTAssertThrowsError(try OpenedImport(source, format: .documents, suggestedName: name).copy(into: output), name)
        }
        let writer = try FileHandle(forWritingTo: source)
        try writer.truncate(atOffset: 32 * 1_048_576 + 1)
        try writer.close()
        XCTAssertThrowsError(try OpenedImport(source, format: .documents).copy(into: output)) {
            XCTAssertTrue($0.localizedDescription.contains("32 MB"))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    func testGeneratedPasteSuffixMustAgreeWithTheSelectedRepresentation() throws {
        let source = try directory().appendingPathComponent("provider.tmp")
        let output = try directory()
        func copy(_ suffix: String) throws -> URL {
            try OpenedImport(source, format: .documents, suggestedName: "文档." + suffix,
                             generatedNoteSuffix: true).copy(into: output)
        }
        try Data("%PDF-1.7\n".utf8).write(to: source)
        XCTAssertThrowsError(try copy("docx"))
        try Data([0x50, 0x4b, 0x03, 0x04, 0, 1, 2, 3]).write(to: source)
        XCTAssertThrowsError(try copy("pdf"))
        XCTAssertThrowsError(try copy("docx"))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        try FileManager.default.removeItem(at: source)
        try WordDocument.write(to: source) { try $0.append(text: "文档正文") }
        XCTAssertThrowsError(try copy("pdf"))
        XCTAssertTrue(try DocumentMarkdown.convert(copy("docx"), title: "").contains("文档正文"))
    }

    #if canImport(UniformTypeIdentifiers)
    func testTextRepresentationCannotRelabelAnUnsupportedNamedDocument() async throws {
        let file = try directory().appendingPathComponent("provider.tmp")
        try Data("真实文本".utf8).write(to: file)
        func paste(_ name: String?) -> ImportItem {
            let provider = NSItemProvider()
            provider.suggestedName = name
            provider.registerFileRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, fileOptions: [],
                                                visibility: .all) { send in
                send(file, false, nil)
                return nil
            }
            return ImportItem.pasted(provider, format: .documents)
        }
        let output = try directory()
        for name in ["模板.doc", "副本.zip.tmp", "未知.bin"] {
            do {
                _ = try await paste(name).copy(into: output)
                XCTFail("Preview relabelled \(name)")
            } catch let error as ImportFailure {
                XCTAssertTrue(error.localizedDescription.contains("DOCX"))
            }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        let text = try await paste(nil).copy(into: output)
        XCTAssertEqual(text.url.pathExtension, "txt")
        XCTAssertEqual(try DocumentMarkdown.convert(text.url, title: ""), "真实文本")
    }
    #endif

    private func package(types: String?, relations: String?, body: String) throws -> URL {
        let source = try directory().appendingPathComponent("资料.tmp")
        try Data().write(to: source)
        let file = try FileHandle(forWritingTo: source)
        defer { try? file.close() }
        var archive = OfficeArchive(file: file)
        if let types { try archive.add("[Content_Types].xml", types) }
        if let relations { try archive.add("_rels/.rels", relations) }
        try archive.add("word/document.xml", body)
        try archive.finish()
        return source
    }

    func testCoordinatedStrictWordRequiresValidDeclarationsInternalTargetAndBody() async throws {
        let mime = "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"
        let types = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Override PartName="/word/document.xml" ContentType="\(mime)"/>
        </Types>
        """
        let relations = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"
            Target="/word/document.xml"/>
        </Relationships>
        """
        let body = """
        <x:document xmlns:x="http://purl.oclc.org/ooxml/wordprocessingml/main">
          <x:body><x:p><x:r><x:t>保留正文</x:t></x:r></x:p></x:body>
        </x:document>
        """
        let source = try package(types: types, relations: relations, body: body)
        let selected = ImportItem.inPlace(source, access: FileAccess(url: source), format: .documents)
        let result = try await selected.copy(into: directory())
        XCTAssertEqual(result.name, "资料.docx")
        XCTAssertEqual(try Data(contentsOf: result.url), try Data(contentsOf: source))
        XCTAssertTrue(try DocumentMarkdown.convert(result.url, title: "").contains("保留正文"))

        let output = try directory()
        let macro = "application/vnd.ms-word.document.macroEnabled.main+xml"
        let invalid: [(String?, String?, String)] = [
            (nil, nil, body),
            (types, nil, body),
            (types.replacingOccurrences(of: mime, with: macro), relations, body),
            (types, relations.replacingOccurrences(of: "Target=", with: "TargetMode=\"External\" Target="), body),
            (types, relations.replacingOccurrences(of: "/word/", with: "/other/"), body),
            (types, relations, body.replacingOccurrences(of: "x:body", with: "x:other")),
            (types, relations, body.replacingOccurrences(of: "x:document", with: "x:other")),
            (types, relations, "<!DOCTYPE document>" + body),
            (types, relations, String(body.dropLast()))
        ]
        for (index, entry) in invalid.enumerated() {
            let file = try package(types: entry.0, relations: entry.1, body: entry.2)
            XCTAssertThrowsError(try OpenedImport(file, format: .documents).copy(into: output), "case \(index)") {
                XCTAssertTrue($0.localizedDescription.contains("DOCX"))
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        }
    }

    func testDriveNameBudgetIncludesMultibyteStemAndExtensionWithoutTruncation() async throws {
        let root = try directory()
        let stem = String(repeating: "文", count: 68) + "📄📄📄"
        let exact = stem + ".pdf"
        let over = "A" + exact
        XCTAssertEqual(exact.utf8.count, 220)
        XCTAssertEqual(over.utf8.count, 221)
        XCTAssertTrue(DriveRequest.validName(exact))
        XCTAssertFalse(DriveRequest.validName(over))
        XCTAssertEqual(try DriveFile.pastedName(stem, preferredExtension: "pdf"), exact)
        func checkLengthError(_ error: Error) {
            guard case DriveFileError.nameTooLong(221) = error else { return XCTFail(error.localizedDescription) }
            XCTAssertTrue(error.localizedDescription.contains("220"))
            XCTAssertTrue(error.localizedDescription.contains("UTF-8"))
            XCTAssertTrue(error.localizedDescription.contains("缩短"))
        }
        XCTAssertThrowsError(try DriveFile.pastedName("A" + stem, preferredExtension: "pdf"), "", checkLengthError)
        XCTAssertThrowsError(try DriveFile(name: over, size: 1), "", checkLengthError)
        let longURL = root.appendingPathComponent(over)
        let legalURL = root.appendingPathComponent(exact)
        try Data([1]).write(to: longURL)
        try Data([2]).write(to: legalURL)
        XCTAssertThrowsError(try ImportFormat.drive.validate(longURL), "", checkLengthError)
        var picker = PickerTransfer()
        XCTAssertTrue(picker.begin(.drive, folder: false))
        let items = picker.capture([longURL, legalURL], format: .drive)
        XCTAssertTrue(picker.begin(.drive, folder: false))
        let batch = await DriveImportBatch.prepare(items, existing: []) { _, _ in }
        XCTAssertEqual(batch.files.map(\.name), [exact])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(batch.files.first).url), Data([2]))
        XCTAssertEqual(batch.failures.count, 1)
        XCTAssertTrue(batch.issue?.contains("221") == true)
        XCTAssertTrue(batch.issue?.contains("220") == true)
        XCTAssertTrue(batch.issue?.contains("缩短") == true)
        XCTAssertEqual(try Data(contentsOf: longURL), Data([1]))
    }
}
