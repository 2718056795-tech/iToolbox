import XCTest
@testable import ToolboxCore

final class TimelineNotesTests: XCTestCase {
    private func parse(_ text: String) throws -> [NoteCue] {
        try TimelineNotes.parse(Data(text.utf8))
    }

    private func note(_ link: String) throws -> String {
        let source = try XCTUnwrap(URL(string: link))
        return try TimelineNotes.markdown([NoteCue(start: 74.91, text: "第二段")], title: "测试", source: source)
    }

    func testSRTWithBOMMultilineAndOutOfOrderTimestamps() throws {
        let input = """
        1
        01:00:01,250 --> 01:00:02,900
        <i>晚安</i> &amp; goodbye
        {\\an8}晚安

        2
        00:00:00,015 --> 00:00:10,000
        <font color="red">你好</font><br />世界
        """
        let expected = [NoteCue(start: 0.015, end: 10, text: "你好\n世界"),
                        NoteCue(start: 3601.25, end: 3602.9, text: "晚安 & goodbye\n晚安")]
        XCTAssertEqual(try parse("\u{FEFF}" + input.replacingOccurrences(of: "\n", with: "\r\n")), expected)
        XCTAssertEqual(try TimelineNotes.parse(XCTUnwrap(input.data(using: .utf16))), expected)
    }

    func testVTTSkipsMetadataAndDeduplicatesOnlyActiveLines() throws {
        let input = """
        WEBVTT - Example
        Language: zh-CN

        NOTE ignored
        00:00.000 --> 00:10.000
        不应出现

        STYLE
        ::cue { color: lime; }

        REGION
        id:top

        cue-1
        00:00.250 --> 00:04.000 line:0 align:start
        <v 甲><c.a>开场</c></v>
        <00:01.500>第一行

        00:01.000 --> 00:03.000
        <b>另一位</b>

        00:01.000 --> 00:04.000
        第三位

        00:02.000 --> 00:05.000
        第一行
        第二行

        00:04.000 --> 00:06.000
        开场
        第二行

        00:06.000 --> 00:07.000
        第二行

        00:08.000 --> 00:09.000
        第二行

        00:10.000 --> 00:11.000
        <b> </b>&nbsp;
        """
        let cues = try parse(input)
        XCTAssertEqual(cues, [
            NoteCue(start: 0.25, end: 4, text: "开场\n第一行"),
            NoteCue(start: 1, end: 3, text: "另一位"),
            NoteCue(start: 1, end: 4, text: "第三位"),
            NoteCue(start: 2, end: 5, text: "第一行\n第二行"),
            NoteCue(start: 4, end: 6, text: "开场\n第二行"),
            NoteCue(start: 6, end: 7, text: "第二行"),
            NoteCue(start: 8, end: 9, text: "第二行")
        ])
        let note = try TimelineNotes.markdown(cues, title: "测试", source: nil)
        XCTAssertEqual(note.components(separatedBy: "\n").filter { $0.hasPrefix("- ") }, [
            "- **00:00** 开场 第一行", "- **00:01** 另一位", "- **00:01** 第三位",
            "- **00:02** 第二行", "- **00:08** 第二行"
        ])
    }

    func testMalformedInputAndLimits() {
        for text in ["", "WEBVTT", "只有文字", "00:00.000 --> 00:00.000\n空",
                     "00:59.000 --> 00:50.000\n倒序", "00:60.000 --> 01:30.000\n越界",
                     "00:00.990 --> 01:30.aa0\n错误", "00:00.000 --> 00:01.000\n<b></b>"] {
            XCTAssertThrowsError(try parse(text), text)
        }
        XCTAssertThrowsError(try TimelineNotes.parse(Data([0xFF, 0x00])))
        XCTAssertThrowsError(try TimelineNotes.parse(Data(repeating: 0, count: TimelineNotes.byteLimit + 1)))
        let tooMany = String(repeating: "00:00.000 --> 00:01.000\n\n", count: TimelineNotes.cueLimit + 1)
        XCTAssertThrowsError(try parse(tooMany)) { error in
            XCTAssertTrue(error.localizedDescription.contains("2 万"))
        }
    }

    func testNonRollingCaptionsRetainRepeatedSpeechAndSimultaneousLines() throws {
        let cues = try parse("""
        1
        00:00:01,000 --> 00:00:02,000
        再见。

        2
        00:00:02,000 --> 00:00:03,000
        再见。

        3
        00:00:02,000 --> 00:00:04,000
        再见。
        """)
        let note = try TimelineNotes.markdown(cues, title: "口语", source: nil, deduplicateRolling: false)
        XCTAssertEqual(note.components(separatedBy: "\n").filter { $0.hasPrefix("- ") }, [
            "- **00:01** 再见。", "- **00:02** 再见。", "- **00:02** 再见。"
        ])
        let rolling = try TimelineNotes.markdown(cues, title: "滚动字幕", source: nil)
        XCTAssertEqual(rolling.components(separatedBy: "\n").filter { $0.hasPrefix("- ") }, ["- **00:01** 再见。"])
    }

    func testPartialMarkerSurvivesFilenameLengthLimit() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let title = String(repeating: "长标题", count: 30)
        let cue = NoteCue(start: 2, end: 3, text: "已确认")
        for partial in [true, false] {
            let name = TimelineNotes.subtitleTitle(title, partial: partial)
            let file = try await SRTExport.write([cue], title: name, into: folder)
            XCTAssertEqual(file.lastPathComponent.hasPrefix("部分字幕_"), partial)
            XCTAssertEqual(try TimelineNotes.parse(Data(contentsOf: file)), [cue])
        }
    }

    func testMarkdownGroupsMinutesInOrderAndEscapesImportedText() throws {
        let input = [
            NoteCue(start: 3601.25, text: "重听"),
            NoteCue(start: 61.8, text: "第二节"),
            NoteCue(start: 1, text: "  一\n二   "),
            NoteCue(start: 1, text: "一 二"),
            NoteCue(start: 2, text: "![图片](https://example.org) <img>"),
            NoteCue(start: 3, text: "  ")
        ]
        let note = try TimelineNotes.markdown(input, title: " 开场\n记录 ", source: nil)
        XCTAssertTrue(note.hasPrefix("# 开场 记录\n\n## 时间轴\n"))
        XCTAssertEqual(note.components(separatedBy: "### ").count, 4)
        XCTAssertTrue(note.contains("### 00:00\n\n- **00:01** 一 二"))
        XCTAssertEqual(note.components(separatedBy: "一 二").count, 2)
        XCTAssertTrue(note.contains(#"!\[图片\](https://example.org) \<img\>"#))
        XCTAssertTrue(note.contains("### 01:00\n\n- **01:01** 第二节"))
        XCTAssertTrue(note.hasSuffix("### 01:00:00\n\n- **01:00:01** 重听\n"))
        XCTAssertFalse(note.contains("原视频"))
    }

    func testVideoLinksRebuiltFromIDsOnly() throws {
        let cases = [
            ("https://m.bilibili.com/video/BV0000000000/?p=2&spm_id_from=secret&t=3#private",
             "https://www.bilibili.com/video/BV0000000000?p=2&t=74"),
            ("https://www.bilibili.com/video/av123?token=secret", "https://www.bilibili.com/video/av123?t=74"),
            ("https://b23.tv/aB123xy?share_token=secret", "https://b23.tv/aB123xy?t=74"),
            ("https://youtu.be/abcd-012_34?si=secret", "https://www.youtube.com/watch?v=abcd-012_34&t=74s"),
            ("https://youtube.com/watch?list=secret&v=abcd-012_34#private", "https://www.youtube.com/watch?v=abcd-012_34&t=74s"),
            ("https://m.youtube.com/shorts/abcd-012_34?feature=secret", "https://www.youtube.com/watch?v=abcd-012_34&t=74s")
        ]
        for (source, target) in cases {
            XCTAssertNoThrow(try TimelineNotes.validate(XCTUnwrap(URL(string: source))))
            let markdown = try note(source)
            XCTAssertTrue(markdown.contains("[01:14](\(target)) 第二段"), source)
            XCTAssertFalse(markdown.contains("secret"))
            XCTAssertFalse(markdown.contains("private"))
        }
    }

    func testPrivateOrUnsupportedSourcesNeverReachMarkdown() {
        for bad in ["file:///private/folder/movie.mp4", "http://b23.tv/abc1234",
                    "https://youtu.be.example.org/abcd-012_34", "https://example.com/watch?v=abcd-012_34",
                    "https://user:password@b23.tv/abc1234", "https://www.bilibili.com:9999/video/av123",
                    "https://b23.tv/abc1234/secret", "https://www.bilibili.com/account/secret",
                    "https://youtube.com/redirect?v=abcd-012_34", "https://youtube.com/watch?v=abc%29%28file",
                    "https://youtube.com/watch?v=abcd-012_34%0A"] {
            XCTAssertThrowsError(try TimelineNotes.validate(XCTUnwrap(URL(string: bad))), bad)
            XCTAssertThrowsError(try note(bad), bad)
        }
    }

    func testMarkdownValidatesExternalCues() {
        for value in [Double.nan, .infinity, -1, .greatestFiniteMagnitude] {
            XCTAssertThrowsError(try TimelineNotes.markdown([NoteCue(start: value, text: "内容")], title: "", source: nil))
        }
        let tooMany = Array(repeating: NoteCue(start: 1, text: "内容"), count: TimelineNotes.cueLimit + 1)
        XCTAssertThrowsError(try TimelineNotes.markdown(tooMany, title: "", source: nil))
        XCTAssertThrowsError(try TimelineNotes.markdown([], title: "", source: nil))
    }
}
