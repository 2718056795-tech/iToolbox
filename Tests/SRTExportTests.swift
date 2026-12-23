import XCTest
@testable import ToolboxCore

final class SRTExportTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testWebVTTRoundTripKeepsOverlapsRepeatsAndLineBreaks() async throws {
        let input = """
        WEBVTT

        00:01.025 --> 00:04.125 align:start
        甲方第一行
        第二行

        00:02.010 --> 00:05.000
        第二行
        第三行

        00:02.010 --> 00:06.030
        同时发言 🌊
        """
        let original = try TimelineNotes.parse(Data(input.utf8))
        let file = try await SRTExport.write(original, title: "笔记.VTT", into: directory())
        XCTAssertEqual(file.lastPathComponent, "笔记.srt")
        let data = try Data(contentsOf: file)
        XCTAssertEqual(try TimelineNotes.parse(data), original)
        let expected = """
        1
        00:00:01,025 --> 00:00:04,125
        甲方第一行
        第二行

        2
        00:00:02,010 --> 00:00:05,000
        第二行
        第三行

        3
        00:00:02,010 --> 00:00:06,030
        同时发言 🌊
        """
        XCTAssertEqual(data, Data((expected + "\n\n").utf8))
    }

    func testLiteralTagsRemainVisibleWhenReopened() async throws {
        let cues = [NoteCue(start: 0, end: 1, text: "<b> &amp; <i>hello</i> 2 > 1")]
        let file = try await SRTExport.write(cues, title: "字面标记", into: directory())
        XCTAssertEqual(try TimelineNotes.parse(Data(contentsOf: file)), cues)
    }

    func testHoursRoundingMissingEndsAndWhitespace() async throws {
        let cues = [
            NoteCue(start: 360_000, text: "尾段"),
            NoteCue(start: 3599.9996, end: 3600.0004, text: "短句"),
            NoteCue(start: 59.9996, text: "  一\r\n  \n\t二\r三  "),
            NoteCue(start: 60, text: "同一时间"),
            NoteCue(start: 60.1, text: " \t\n"),
            NoteCue(start: 60.125, text: "下一句")
        ]
        let file = try await SRTExport.write(cues, title: "", into: directory())
        XCTAssertEqual(file.lastPathComponent, "字幕.srt")
        let output = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(output.hasPrefix("1\n00:01:00,000 --> 00:01:00,125\n一\n二\n三\n\n"))
        XCTAssertTrue(output.contains("2\n00:01:00,000 --> 00:01:00,125\n同一时间"))
        XCTAssertTrue(output.contains("3\n00:01:00,125 --> 00:01:03,125\n下一句"))
        XCTAssertTrue(output.contains("4\n01:00:00,000 --> 01:00:00,001\n短句"))
        XCTAssertTrue(output.hasSuffix("5\n100:00:00,000 --> 100:00:03,000\n尾段\n\n"))
        XCTAssertEqual(try TimelineNotes.parse(Data(output.utf8)).count, 5)
    }

    func testInvalidBoundsAndEmptyBodiesLeaveNoOutput() async throws {
        let folder = try directory()
        let invalid: [[NoteCue]] = [
            [], [.init(start: 0, text: " \n")], [.init(start: 1, text: "甲\0乙")],
            [.init(start: -.infinity, text: "错误")], [.init(start: .nan, text: "错误")],
            [.init(start: -1, text: "错误")], [.init(start: TimelineNotes.maxTime, text: "错误")],
            [.init(start: 1, end: .nan, text: "错误")], [.init(start: 1, end: .infinity, text: "错误")],
            [.init(start: 1, end: 1, text: "错误")], [.init(start: 1, end: 0, text: "错误")],
            [.init(start: 1, end: TimelineNotes.maxTime + 1, text: "错误")],
            [.init(start: 1, text: String(repeating: "a", count: TimelineNotes.byteLimit + 1))],
            Array(repeating: .init(start: 1, text: "行"), count: TimelineNotes.cueLimit + 1)
        ]
        for (index, cues) in invalid.enumerated() {
            do {
                _ = try await SRTExport.write(cues, title: "错误", into: folder)
                XCTFail("无效字幕 \(index) 不可导出")
            } catch { XCTAssertTrue(error is DocumentMarkdown.Failure) }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testNoPathEscapeOverwriteOrCancelledFiles() async throws {
        let folder = try directory()
        let cues = [NoteCue(start: 0.1, text: "原文")]
        let file = try await SRTExport.write(cues, title: "../:/\\海岸.SRT", into: folder)
        XCTAssertEqual(file.standardizedFileURL, folder.appendingPathComponent("海岸.srt").standardizedFileURL)
        let bytes = try Data(contentsOf: file)
        do {
            _ = try await SRTExport.write([.init(start: 1, text: "覆盖")], title: "海岸", into: folder)
            XCTFail("不能覆盖同名文件")
        } catch { XCTAssertTrue(error.localizedDescription.contains("已存在")) }
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SRTExport.write(cues, title: "取消", into: folder)
        }
        do { _ = try await job.value; XCTFail("未取消") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["海岸.srt"])
    }
}
