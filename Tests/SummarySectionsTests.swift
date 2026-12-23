import Foundation
import XCTest
@testable import ToolboxCore

final class SummarySectionsTests: XCTestCase {
    func testPreservesOrderAndOriginalWhileGenerating() async throws {
        let first = String(repeating: "海", count: 950) + "\n"
        let second = String(repeating: "山", count: 560)
        var received = [String]()
        let tracker = Progress(totalUnitCount: -1)
        let heading = try await SummarySections.make(first + second, progress: tracker) { section in
            received.append(section)
            return "- 第 \(received.count) 段"
        }
        XCTAssertEqual(received, [first, second])
        XCTAssertEqual(heading, "## 本机 AI 摘要\n\n- 第 1 段\n- 第 2 段\n\n---\n\n")
        XCTAssertEqual(tracker.fractionCompleted, 1)
    }

    func testModelContextLimitRetriesOnlyTheOversizedSection() async throws {
        let body = String(repeating: "👨‍👧天", count: 800)
        var accepted = [String]()
        var calls = 0
        let tracker = Progress(totalUnitCount: -1)
        _ = try await SummarySections.make(body, progress: tracker) { section in
            calls += 1
            if section.count > 610 { throw SummarySections.Failure.context }
            accepted.append(section)
            return "摘要"
        }
        XCTAssertEqual(calls, 4)
        XCTAssertEqual(accepted.map(\.count), [600, 600, 400])
        XCTAssertEqual(accepted.joined(), body)
        XCTAssertEqual(tracker.totalUnitCount, 3)
        XCTAssertEqual(tracker.fractionCompleted, 1)
    }

    func testBlankAndOverLimitSkipGeneration() async {
        for body in ["  \n  \t", String(repeating: "a", count: 48_001), String(repeating: "👨‍👧", count: 16_000)] {
            do {
                _ = try await SummarySections.make(body, progress: Progress(totalUnitCount: 0)) { _ in
                    XCTFail("不应调用模型")
                    return ""
                }
                XCTFail("应拒绝空文档和超长文档")
            } catch { XCTAssertTrue(error is SummarySections.Failure) }
        }
    }

    func testEmptySecondResponseCannotOverwriteDocumentWithPartialSummary() async throws {
        let body = String(repeating: "示", count: 2_000)
        do {
            _ = try await SummarySections.make(body, progress: Progress(totalUnitCount: 0)) { section in
                section.count == 1_200 ? "第一段" : " \t"
            }
            XCTFail("不能发布不完整的摘要")
        } catch SummarySections.Failure.noResult {}
    }

    func testCancelInsideGenerationPreventsAnyResult() async {
        let task = Task {
            try await SummarySections.make("测试", progress: Progress(totalUnitCount: 0)) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return "已经取消"
            }
        }
        do {
            _ = try await task.value
            XCTFail("不应在取消后改写正文")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
