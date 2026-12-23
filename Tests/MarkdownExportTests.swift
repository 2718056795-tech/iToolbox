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

    private func plain(_ draft: String) async throws -> String {
        let folder = try directory()
        let file = try await MarkdownExport.write(draft, title: "笔记", into: folder, format: .plainText)
        XCTAssertEqual(file.lastPathComponent, "笔记.txt")
        return try String(contentsOf: file, encoding: .utf8)
    }

    func testTimelineRetainsSourceOnceAndPreservesSpokenText() async throws {
        let cue = NoteCue(start: 3671, text: "保留 *号*、[括号]、A_B、3.14 和 <原文>。")
        let draft = try TimelineNotes.markdown([cue], title: "海岸", source: URL(string: "https://youtu.be/abcdefghijk?track=secret"))
        let result = try await plain(draft)
        XCTAssertEqual(result, "海岸\n\n原视频 https://www.youtube.com/watch?v=abcdefghijk\n\n时间轴\n\n01:01:00\n\n01:01:11 \(cue.text)\n")
        let offline = try TimelineNotes.markdown([cue], title: "本机", source: nil)
        let text = try await plain(offline)
        XCTAssertTrue(text.hasSuffix("01:01:11 \(cue.text)\n"))
        XCTAssertFalse(text.contains("**"))
    }

    func testCSVAndLiteralEscapes() async throws {
        let folder = try directory()
        let csv = folder.appendingPathComponent("原件.csv")
        let source = "编号,地点,备注,空列\n001,北|岸,\"& <3> **内容**\n1.50\",\n002,,&lt;原件&gt;,尾列"
        try Data(source.utf8).write(to: csv)
        let draft = try DocumentMarkdown.convert(csv, title: "记录")
        let result = try await plain(draft)
        XCTAssertEqual(result, "记录\n\n编号\t地点\t备注\t空列\n001\t北|岸\t& <3> **内容**\n1.50\t\n002\t\t&lt;原件&gt;\t尾列\n")
        XCTAssertEqual(try Data(contentsOf: csv), Data(source.utf8))
    }

    func testCodeJSONAndPlainInputStayLiteral() async throws {
        let code = #"{"id":"001","text":"**标题** | &lt; &gt;","folder":"C:\\Notes"}"#
        let output = try await plain("# 原件\n\n```json\n\(code)\n```\n")
        XCTAssertEqual(output, "原件\n\n\(code)\n")
        let ordinary = "C# 和 #42\n价格 -12.25 元，2 * 4 = 8，x ** 2。\nC:\\Notes\\data.txt\n\n|x| + |y|"
        let clean = try await plain(ordinary)
        XCTAssertEqual(clean, ordinary)
        let escaped = "# 标记 **内容** | 表格 & &lt; <字> _下划线_ [字] ~标题~ `命令`"
        let literal = try await plain(DocumentMarkdown.escape(escaped))
        XCTAssertEqual(literal, escaped)
    }

    func testPlainExportPreservesNumericSignsAndComparisons() async throws {
        let input = "- 12 ℃\n+ 3 ℃\n> 80%\n< 20%\n> -2.5\n-  .75\n+ ３.５"
        let typed = try await plain(input)
        XCTAssertEqual(typed, input)

        let source = try directory().appendingPathComponent("读数.txt")
        try Data(input.utf8).write(to: source)
        let imported = try DocumentMarkdown.convert(source, title: "读数")
        let text = try await plain(imported)
        XCTAssertEqual(text, "读数\n\n" + input)
        XCTAssertEqual(try Data(contentsOf: source), Data(input.utf8))
    }

    func testNumericSignsDoNotChangeMarkdownListOrTableHandling() async throws {
        let draft = "- 一周计划\n+ 另一项\n> 引文\n- **00:02** - 12 ℃\n- [00:11](https://example.invalid) > 80%\n\n| 读数 | 变化 |\n| --- | --- |\n| - 12 | + 3 |"
        let result = try await plain(draft)
        XCTAssertEqual(result, "一周计划\n另一项\n引文\n00:02 - 12 ℃\n00:11 > 80%\n\n读数\t变化\n- 12\t+ 3")
    }

    func testDoesNotEmitHiddenPrivateTargetsOrDuplicateSuffixes() async throws {
        let folder = try directory()
        let draft = "## **原文要点**\r\n- [01:12](https://example.invalid/t(old)?token=hidden) 测试\r\n---\r\n[文件](file:///private/secret) [用户](https://user:pass@example.invalid) [参考](https://example.invalid/article(1))"
        let md = try await MarkdownExport.write(draft, title: "资料.md", into: folder)
        let txt = try await MarkdownExport.write(draft, title: "资料.MARKDOWN", into: folder, format: .plainText)
        XCTAssertEqual(md.lastPathComponent, "资料.md")
        XCTAssertEqual(txt.lastPathComponent, "资料.txt")
        XCTAssertEqual(try Data(contentsOf: md), Data(draft.utf8))
        XCTAssertEqual(try String(contentsOf: txt, encoding: .utf8), "原文要点\n01:12 测试\n文件 用户 参考 https://example.invalid/article(1)")
    }

    func testEmptyCancelledOrConflictingPlainExportLeavesOriginalAlone() async throws {
        let folder = try directory()
        let source = folder.appendingPathComponent("原文.txt")
        try Data("初稿".utf8).write(to: source)
        for (draft, title) in [("新内容", "原文.txt"), ("```swift\n```\n---\n", "空白")] {
            do {
                _ = try await MarkdownExport.write(draft, title: title, into: folder, format: .plainText)
                XCTFail("不得覆盖原件或导出空文件")
            } catch { XCTAssertTrue(error is DocumentMarkdown.Failure) }
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MarkdownExport.write("内容", title: "取消", into: folder, format: .plainText)
        }
        do { _ = try await task.value; XCTFail("不应忽略取消") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["原文.txt"])
        XCTAssertEqual(try Data(contentsOf: source), Data("初稿".utf8))
    }

    func testLongSingleLineTextKeepsTheEnd() async throws {
        let long = String(repeating: "沿海散步 123. ", count: 100_000)
        let result = try await plain(long + "\n**结尾**")
        XCTAssertEqual(result.utf8.count, long.utf8.count + "\n结尾".utf8.count)
        XCTAssertTrue(result.hasSuffix("123. \n结尾"))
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
            for format in MarkdownExport.Format.allCases {
                let file = try await MarkdownExport.write("保留文字", title: title, into: folder, format: format)
                XCTAssertEqual(file.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
                XCTAssertTrue(DriveRequest.validName(file.lastPathComponent))
                XCTAssertEqual(file.pathExtension, format.rawValue)
                XCTAssertEqual(try Data(contentsOf: file), Data("保留文字".utf8))
            }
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
