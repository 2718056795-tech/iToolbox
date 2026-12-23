import Foundation
import XCTest
@testable import ToolboxCore

final class MarkdownExportTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testEditedChineseDocumentIsReadableAndOriginalUnchanged() async throws {
        let folder = try directory()
        let source = folder.appendingPathComponent("会议记录.txt")
        let original = Data("第一项\r\n修改时间".utf8)
        try original.write(to: source)
        let item = ImportItem.picked(source, format: .documents)
        let copy = try await item.copy(into: folder)
        let draft = try DocumentMarkdown.convert(copy.url, title: "会议记录") + "\n\n- [x] 已完成"
        let result = try await MarkdownExport.write(draft, title: "会议记录", into: folder)
        XCTAssertEqual(result.lastPathComponent, "会议记录.md")
        XCTAssertEqual(try Data(contentsOf: result), Data(draft.utf8))
        XCTAssertEqual(try DocumentMarkdown.convert(result, title: "不应插入"), draft)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testRealSubtitleFilesRoundTripAsMarkdown() async throws {
        for (ext, contents) in [
            ("srt", "1\r\n00:01:26,000 --> 00:01:27,100\r\n字幕内容\r\n"),
            ("vtt", "WEBVTT\n\n01:26.000 --> 01:27.100\n字幕内容\n")
        ] {
            let folder = try directory()
            let source = folder.appendingPathComponent("散步." + ext)
            try Data(contents.utf8).write(to: source)
            let copy = try await ImportItem.picked(source, format: .subtitles).copy(into: folder)
            let cues = try TimelineNotes.parse(Data(contentsOf: copy.url))
            let draft = try TimelineNotes.markdown(cues, title: "散步", source: nil)
            let result = try await MarkdownExport.write(draft, title: "散步", into: folder)
            let reopened = try DocumentMarkdown.convert(result, title: "")
            XCTAssertEqual(draft, reopened)
            XCTAssertTrue(reopened.contains("01:26") && reopened.contains("字幕内容"))
        }
    }

    func testNamesCannotEscapeFolderOrExceedFileSystemBounds() async throws {
        for title in ["../上一级/资料:标题\\校验", "\n./:..", String(repeating: "👍🏽", count: 60),
                      "a" + String(repeating: "\u{0301}", count: 300), "会议|纪要<>?*\""] {
            let folder = try directory()
            let file = try await MarkdownExport.write("保留文字", title: title, into: folder)
            XCTAssertEqual(file.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
            XCTAssertTrue(DriveRequest.validName(file.lastPathComponent))
            XCTAssertEqual(file.pathExtension, "md")
            XCTAssertEqual(try Data(contentsOf: file), Data("保留文字".utf8))
        }
    }

    func testNeverReplaceSourceOnFailureOrCancellation() async throws {
        let folder = try directory()
        let source = folder.appendingPathComponent("原文.md")
        try Data("原文".utf8).write(to: source)
        do {
            _ = try await MarkdownExport.write("新内容", title: "原文", into: folder)
            XCTFail("不允许覆盖原文")
        } catch { XCTAssertTrue(error is DocumentMarkdown.Failure) }
        do {
            _ = try await MarkdownExport.write("  \n", title: "空白", into: folder)
            XCTFail("不允许导出空白内容")
        } catch { XCTAssertTrue(error.localizedDescription.contains("为空")) }
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MarkdownExport.write("正文", title: "取消", into: folder)
        }
        do { _ = try await job.value; XCTFail("已取消") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["原文.md"])
        XCTAssertEqual(try Data(contentsOf: source), Data("原文".utf8))
    }
}
