import Foundation
import XCTest
@testable import ToolboxCore

final class NoteHighlightsTests: XCTestCase {
    private func highlights(_ text: String) async throws -> String {
        try await NoteHighlights.make(text, progress: Progress(totalUnitCount: -1))
    }

    func testTimestampedNotesKeepSpeechAndOmitSourceURLs() async throws {
        let cues = [
            NoteCue(start: 2, text: "沿海岸步道向北。"),
            NoteCue(start: 9, text: "沿海岸步道向北。"),
            NoteCue(start: 86, text: "傍晚抵达灯塔。")
        ]
        let expected = "## 原文要点\n\n- **00:02** 沿海岸步道向北。\n- **01:26** 傍晚抵达灯塔。\n\n---\n\n"
        for source in [nil, URL(string: "https://youtu.be/abcdefghijk")] {
            let text = try TimelineNotes.markdown(cues, title: "海边散步", source: source)
            let progress = Progress(totalUnitCount: -1)
            let result = try await NoteHighlights.make(text, progress: progress)
            XCTAssertEqual(result, expected)
            XCTAssertEqual(progress.fractionCompleted, 1)
        }
    }

    func testShortTextAndMixedLanguages() async throws {
        let single = try await highlights("好。")
        XCTAssertEqual(single, "## 原文要点\n\n- 好。\n\n---\n\n")
        let multi = try await highlights("# 记录\n出发！ We walked 1.5 km.  回家。\n- 出发！\n* WE WALKED 1.5 KM.")
        XCTAssertEqual(multi, "## 原文要点\n\n- 出发！\n- We walked 1.5 km.\n- 回家。\n\n---\n\n")
    }

    func testRankingAndSourceOrder() async throws {
        let text = """
        # 周会
        早。
        这一周的准备工作已经结束。
        好。
        目标是把等待时间降至 5 分钟。
        我们已经完成第一阶段的测试。
        We should review the results tomorrow.
        结果符合预期。
        """
        let prefix = try await highlights(text)
        let lines = prefix.components(separatedBy: "\n").filter { $0.hasPrefix("- ") }
        XCTAssertEqual(lines, [
            "- 这一周的准备工作已经结束。", "- 目标是把等待时间降至 5 分钟。",
            "- 我们已经完成第一阶段的测试。", "- We should review the results tomorrow.", "- 结果符合预期。"
        ])
        XCTAssertTrue((prefix + text).hasSuffix("---\n\n" + text))
    }

    func testBlankHeadingsAndMetadataAreNotHighlights() async {
        for text in [" \t\n\n", "# 标题\n### 00:00\n- **00:02**", "[原视频](https://example.invalid/video)",
                     "![封面](image.png)\n来源：https://example.invalid\nhttps://example.invalid", "~~~\ncode\n~~~"] {
            do {
                _ = try await highlights(text)
                XCTFail("不应使用标题、空时间轴、链接或代码充当正文")
            } catch NoteHighlights.Failure.empty {}
            catch { XCTFail(error.localizedDescription) }
        }
    }

    func testSizeLimitIsInBytesAndOutputRemainsBounded() async throws {
        let limit = DocumentMarkdown.outputLimit
        let huge = String(repeating: "a", count: limit)
        let short = try await highlights(huge)
        XCTAssertEqual(short, "## 原文要点\n\n- " + String(huge.prefix(180)) + "…\n\n---\n\n")
        do {
            _ = try await highlights(String(repeating: "海", count: limit / 3 + 1))
            XCTFail("应拒绝超过字节上限的文本")
        } catch NoteHighlights.Failure.limit {}
    }

    func testCancellationCannotPublishPartialHighlights() async {
        for cancelProgress in [true, false] {
            let task = Task {
                let progress = Progress(totalUnitCount: -1)
                if cancelProgress { progress.cancel() }
                else { withUnsafeCurrentTask { $0?.cancel() } }
                return try await NoteHighlights.make("正文。", progress: progress)
            }
            do {
                _ = try await task.value
                XCTFail("取消后不能返回原文要点")
            } catch { XCTAssertTrue(error is CancellationError) }
        }
    }
}
