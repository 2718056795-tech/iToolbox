import XCTest
@testable import ToolboxCore

final class NoteDigestTests: XCTestCase {
    private let text = "# 本周进展\n\n设计方案已确认，周五完成交付。\n\n- **01:27** 验收需要两位成员签字。"
    private var progress: Progress { Progress(totalUnitCount: -1) }

    func testOfflineWithoutModelAndNoNetwork() async throws {
        let digest = try await NoteDigest.make(text, progress: progress)
        XCTAssertEqual(digest.source, .offline)
        XCTAssertTrue(digest.heading.hasPrefix("## 原文要点\n"))
        XCTAssertTrue(digest.heading.contains("**01:27** 验收需要两位成员签字。"))
        XCTAssertFalse(digest.heading.contains("AI"))
    }

    func testAvailableModelRemainsPreferred() async throws {
        let summary = "## 本机 AI 摘要\n\n- 周五交付。\n\n---\n\n"
        let digest = try await NoteDigest.make(text, progress: progress) { original, _ in
            XCTAssertEqual(original, self.text)
            return summary
        }
        XCTAssertEqual(digest.source, .model)
        XCTAssertEqual(digest.heading, summary)
    }

    func testUnavailableModelOrEmptyResultAutomaticallyUsesWholeOriginal() async throws {
        let offline = try await NoteDigest.make(text, progress: progress)
        for blank in [false, true] {
            let tracker = progress
            let digest = try await NoteDigest.make(text, progress: tracker) { _, current in
                current.totalUnitCount = 3
                current.completedUnitCount = 1
                if blank { return "  \n" }
                throw NSError(domain: "FoundationModels.LanguageModelSession.GenerationError", code: -1)
            }
            XCTAssertEqual(digest.source, .fallback)
            XCTAssertEqual(digest.heading, offline.heading)
            XCTAssertEqual(tracker.completedUnitCount, tracker.totalUnitCount)
        }
    }

    func testCancelledRequestCannotCreateFallbackOrOverwriteDraft() async throws {
        for cancelViaTracker in [false, true] {
            do {
                _ = try await NoteDigest.make(text, progress: progress) { _, tracker in
                    if cancelViaTracker {
                        tracker.cancel()
                        throw SummarySections.Failure.noResult
                    }
                    throw CancellationError()
                }
                XCTFail("取消后不应改为离线摘录")
            } catch is CancellationError {}
        }
    }

    func testLargeNoteOverModelLimitStillProducesExcerpts() async throws {
        let long = String(repeating: "内容很长。\n", count: 8_800) + "\n" + text
        let digest = try await NoteDigest.make(long, progress: progress) { original, tracker in
            try await SummarySections.make(original, progress: tracker) { _ in
                XCTFail("超过模型限制时不应开始模型请求")
                return ""
            }
        }
        XCTAssertEqual(digest.source, .fallback)
        XCTAssertTrue(digest.heading.contains("周五完成交付"))
    }

    func testNoTextAfterFailurePropagatesLocalExplanation() async throws {
        do {
            _ = try await NoteDigest.make("# 标题", progress: progress) { _, _ in
                throw SummarySections.Failure.noResult
            }
            XCTFail("没有正文时不能报告成功")
        } catch NoteHighlights.Failure.empty {}
    }
}
