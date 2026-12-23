import Foundation
import XCTest
@testable import ToolboxCore

final class SpeechBatchTests: XCTestCase {
    func testFallbackKeepsTheMoreCompleteAttemptWithoutDuplicatingSpeech() {
        let first = [NoteCue(start: 0, text: "开始"), NoteCue(start: 4.3, text: "第二段已经完成")]
        let short = [NoteCue(start: 0.1, text: "开头")]
        XCTAssertEqual(SpeechBatch.bestPartial(first, short), first)
        XCTAssertEqual(SpeechBatch.bestPartial(short, first), first)
        XCTAssertEqual(SpeechBatch.bestPartial(first, []), first)
        XCTAssertEqual(SpeechBatch.bestPartial(first, first), first)
    }

    func testLongRecordingIsBalancedAndRetainsAudioStart() throws {
        let batch = try SpeechBatch(start: 0.332, duration: 501.668)
        XCTAssertEqual(batch.parts.count, 12)
        XCTAssertEqual(batch.pending, batch.parts)
        for (index, part) in batch.parts.enumerated() {
            XCTAssertEqual(part.index, index)
            XCTAssertEqual(part.start, 0.332 + Double(index) * 501.668 / 12, accuracy: 1e-9)
            XCTAssertEqual(part.duration, 501.668 / 12, accuracy: 1e-9)
            XCTAssertLessThanOrEqual(part.duration, 45)
        }
        let end = try XCTUnwrap(batch.parts.last)
        XCTAssertEqual(end.start + end.duration, 502, accuracy: 1e-9)
        XCTAssertEqual(batch.missingTimes, "00:00–08:22")
        XCTAssertEqual(try SpeechBatch(start: 0, duration: 227).missingTimes, "00:00–03:47")
        XCTAssertEqual(try SpeechBatch(start: 0, duration: 45).parts.count, 1)
        XCTAssertEqual(try SpeechBatch(start: 0, duration: 1800).parts.count, 40)
        for value in [0.0, -1, 1800.01, .nan, .infinity] {
            XCTAssertThrowsError(try SpeechBatch(start: 0, duration: value))
        }
        for origin in [-1.0, .nan, .infinity] {
            XCTAssertThrowsError(try SpeechBatch(start: origin, duration: 5))
        }
    }

    func testOnlyIncompletePartsAreRetriedAndReplacedInOrder() async throws {
        let first = try SpeechBatch(start: 40, duration: 180)
        let tracker = Progress(totalUnitCount: -1)
        let partial = try await first.processing(progress: tracker) { part, child in
            XCTAssertFalse(child === tracker)
            child.totalUnitCount = 4
            child.completedUnitCount = 2
            XCTAssertEqual(tracker.fractionCompleted, (Double(part.index) + 0.5) / 4, accuracy: 1e-8)
            if part.index == 0 {
                throw SpeechPartFailure("中断", recovered: [NoteCue(start: 42, text: "海岸")])
            }
            if part.index == 2 { return [] }
            return [NoteCue(start: part.start, text: "第\(part.index)段")]
        }
        XCTAssertEqual(tracker.fractionCompleted, 1)
        XCTAssertEqual(partial.missingTimes, "00:40–01:25")
        XCTAssertEqual(partial.lastIssue, "中断")
        XCTAssertEqual(partial.cues.map(\.start), [42, 85, 175])
        let retry = Progress(totalUnitCount: -1)
        let revised = try await partial.processing(progress: retry) { part, _ in
            XCTAssertEqual(part.index, 0)
            throw SpeechPartFailure("仍未完成", recovered: [NoteCue(start: 42, text: "海岸步道")])
        }
        XCTAssertEqual(retry.totalUnitCount, 1)
        XCTAssertEqual(retry.fractionCompleted, 1)
        let shorter = try await revised.processing(progress: Progress(totalUnitCount: 0)) { _, _ in
            throw SpeechPartFailure("再次中断", recovered: [NoteCue(start: 42, text: "海")])
        }
        XCTAssertEqual(shorter.cues.first?.text, "海岸步道")
        let final = try await shorter.processing(progress: Progress(totalUnitCount: 0)) { part, _ in
            XCTAssertEqual(part.index, 0)
            return [NoteCue(start: 43, text: "沿海岸步道向北")]
        }
        XCTAssertNil(final.lastIssue)
        XCTAssertTrue(final.pending.isEmpty)
        XCTAssertEqual(final.missingTimes, "")
        XCTAssertEqual(final.cues.map(\.text), ["沿海岸步道向北", "第1段", "第3段"])
        let unchanged = try await final.processing(progress: retry) { _, _ in XCTFail(); return [] }
        XCTAssertEqual(unchanged.cues, final.cues)
    }

    func testSilentRetryPreservesConfirmedCuesUntilSuccessfulReplacement() async throws {
        let original = try SpeechBatch(start: 0, duration: 90)
        let interrupted = try await original.processing(progress: Progress(totalUnitCount: 0)) { part, _ in
            if part.index == 0 { return [NoteCue(start: 2, text: "第一段")] }
            throw SpeechPartFailure("中断", recovered: [NoteCue(start: 47, text: "第二段开头")])
        }
        let silent = try await interrupted.processing(progress: Progress(totalUnitCount: 0)) { part, _ in
            XCTAssertEqual(part.index, 1)
            return []
        }
        XCTAssertEqual(silent.cues, interrupted.cues)
        XCTAssertEqual(silent.pending.map(\.index), [1])
        XCTAssertEqual(silent.missingTimes, "00:45–01:30")
        XCTAssertNotNil(silent.lastIssue)
        let completed = try await silent.processing(progress: Progress(totalUnitCount: 0)) { part, _ in
            XCTAssertEqual(part.index, 1)
            return [NoteCue(start: 47, text: "第二段完整内容")]
        }
        XCTAssertTrue(completed.pending.isEmpty)
        XCTAssertNil(completed.lastIssue)
        XCTAssertEqual(completed.cues.map(\.text), ["第一段", "第二段完整内容"])
    }

    func testRetryAfterThreeErrorsReachesLaterAudioThenWrapsInDocumentOrder() async throws {
        let source = try SpeechBatch(start: 0, duration: 501.668)
        var attempts = [Int]()
        func recognize(_ part: SpeechBatch.Part, _: Progress) throws -> [NoteCue] {
            attempts.append(part.index)
            if part.index < 3 { throw SpeechPartFailure("片头中断") }
            return [NoteCue(start: part.start, text: String(part.index))]
        }
        let failed = try await source.processing(progress: Progress(totalUnitCount: 0), recognize: recognize)
        XCTAssertEqual(attempts, [0, 1, 2])
        attempts = []
        let tracker = Progress(totalUnitCount: 0)
        let partial = try await failed.processing(progress: tracker, recognize: recognize)
        XCTAssertEqual(attempts, Array(3..<12) + [0, 1, 2])
        XCTAssertEqual(tracker.fractionCompleted, 1)
        XCTAssertEqual(partial.pending.map(\.index), [0, 1, 2])
        XCTAssertEqual(partial.cues.map(\.start), source.parts.dropFirst(3).map(\.start))
        attempts = []
        let complete = try await partial.processing(progress: Progress(totalUnitCount: 0)) { part, _ in
            attempts.append(part.index)
            return [NoteCue(start: part.start, text: String(part.index))]
        }
        XCTAssertEqual(attempts, [0, 1, 2])
        XCTAssertEqual(complete.cues.map(\.start), source.parts.map(\.start))
        XCTAssertTrue(complete.pending.isEmpty)
    }

    func testThreeConsecutiveErrorsStopButSilenceResetsCount() async throws {
        let input = try SpeechBatch(start: 0, duration: 320)
        var attempts = [Int]()
        let progress = Progress(totalUnitCount: -1)
        let batch = try await input.processing(progress: progress) { part, _ in
            attempts.append(part.index)
            if part.index == 2 { return [] }
            throw NSError(domain: "speech-test", code: 1, userInfo: [NSLocalizedDescriptionKey: "不可用"])
        }
        XCTAssertEqual(attempts, [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(progress.completedUnitCount, 6)
        XCTAssertEqual(batch.lastIssue, "不可用")
        XCTAssertEqual(batch.pending.map(\.index), [0, 1, 3, 4, 5, 6, 7])
        XCTAssertEqual(batch.missingTimes, "00:00–01:20、02:00–05:20")
        let again = try await batch.processing(progress: Progress(totalUnitCount: 0)) { part, _ in
            XCTAssertEqual(part.index, 6)
            throw SpeechPartFailure("请检查权限", stop: true)
        }
        XCTAssertEqual(again.pending, batch.pending)
        XCTAssertEqual(again.lastIssue, "请检查权限")
        attempts = []
        let authorized = try await again.processing(progress: Progress(totalUnitCount: 0)) { part, _ in
            attempts.append(part.index)
            return []
        }
        XCTAssertEqual(attempts, [0, 1, 3, 4, 5, 6, 7])
        XCTAssertTrue(authorized.pending.isEmpty)
    }

    func testShowFirstThreeGroupsOnly() async throws {
        let original = try SpeechBatch(start: 0, duration: 320)
        let result = try await original.processing(progress: Progress(totalUnitCount: 1)) { part, _ in
            if part.index.isMultiple(of: 2) { throw SpeechPartFailure("中断") }
            return []
        }
        XCTAssertEqual(result.pending.count, 4)
        XCTAssertEqual(result.missingTimes, "00:00–00:40、01:20–02:00、02:40–03:20")
    }

    func testCancellationEscapesEvenWhenRecognizerReturnsOrWrapsIt() async throws {
        let original = try SpeechBatch(start: 0, duration: 90)
        for mode in 0...3 {
            let task = Task {
                let progress = Progress(totalUnitCount: 0)
                return try await original.processing(progress: progress) { part, _ in
                    XCTAssertEqual(part.index, 0)
                    switch mode {
                    case 0: throw CancellationError()
                    case 1: progress.cancel()
                    case 2: withUnsafeCurrentTask { $0?.cancel() }
                    default:
                        progress.cancel()
                        throw SpeechPartFailure("中断")
                    }
                    return []
                }
            }
            do {
                _ = try await task.value
                XCTFail("取消后不应继续处理")
            } catch { XCTAssertTrue(error is CancellationError) }
        }
    }
}
