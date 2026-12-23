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

    func testSkipsHeadingsAndTranscriptNoiseWithoutRewritingQuotes() async throws {
        let source = """
        项目目标与结果
        ==============
        Title: Important decisions, 2028
        第 12 页
        Page 3 of 9
        - **00:03** 嗯，那个，呃。
        - **00:04** [Music]
        - **00:09** Speaker 1: Um, well, you know.
        - **00:10** 目标是本周完成测试。
        - **00:11** 嗯，目标是，本周完成测试！
        - **00:15** Well, we agreed to ship on Friday.
        - **00:19** We agreed to ship on Friday!
        - **00:30** 谢谢大家！
        """
        let result = try await highlights(source)
        XCTAssertEqual(result, "## 原文要点\n\n- **00:10** 目标是本周完成测试。\n- **00:15** Well, we agreed to ship on Friday.\n\n---\n\n")
    }

    func testRollingCaptionKeepsFullQuoteAtTheCorrectTime() async throws {
        let source = """
        [1:03] 项目组已经决定
        [1:04] 项目组已经决定下周上线。
        - **100:02:30** The team will review
        - **100:02:31** The team will review the plan tomorrow.
        """
        let result = try await highlights(source)
        XCTAssertEqual(result, "## 原文要点\n\n- **1:04** 项目组已经决定下周上线。\n- **100:02:31** The team will review the plan tomorrow.\n\n---\n\n")
    }

    func testDifferentFactsAreNotDuplicates() async throws {
        let facts = ["版本 2.1 已通过审核。", "版本 2.1 未通过审核。", "The limit is 1.5 kg.",
                     "The limit is 15 kg.", "The limit is 1,5 kg."]
        let result = try await highlights(facts.joined(separator: "\n"))
        XCTAssertEqual(result, "## 原文要点\n\n- " + facts.joined(separator: "\n- ") + "\n\n---\n\n")
    }

    func testManyRepeatedCaptionsKeepTheAnswerAndLastDecision() async throws {
        let intro = "- **00:01** 延期到周五？\n"
        let repeatCue = "- [0:03](https://example.invalid?t=3) 延期到周五。\n- **00:05** 嗯，嗯。\n"
        let text = intro + String(repeating: repeatCue, count: 2_000) + "- **03:09** 截止时间为下午五点。"
        let result = try await highlights(text)
        XCTAssertEqual(result, "## 原文要点\n\n- **0:03** 延期到周五。\n- **03:09** 截止时间为下午五点。\n\n---\n\n")
    }

    func testPrefersDecisionsAndMeasurementsOverLongIntroductions() async throws {
        let intro = "Welcome everyone to our second planning session.\n我们先从上一次讨论的内容开始回顾一下。\nWhat should we do next?"
        let facts = ["林工负责部署。", "截止时间为周五。", "内存占用降低 15%。", "We agreed to retry.", "The deadline is Monday."]
        let result = try await highlights(intro + "\n" + facts.joined(separator: "\n"))
        XCTAssertEqual(result, "## 原文要点\n\n- " + facts.joined(separator: "\n- ") + "\n\n---\n\n")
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
