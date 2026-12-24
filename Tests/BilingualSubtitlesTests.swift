import XCTest
@testable import ToolboxCore

final class BilingualSubtitlesTests: XCTestCase {
    func testExportMaintainsIntervalsOverlapsRepeatsAndMarkup() async throws {
        let original = [
            NoteCue(start: 0.125, end: 1.245, text: "A\n<b> & C"),
            NoteCue(start: 0.125, end: 1.5, text: "Wait"),
            NoteCue(start: 3600, end: 3601.75, text: "Wait")
        ]
        var result = BilingualSubtitles()
        let batch = try result.next(in: original)
        try result.append(["甲\n乙", "等一下", "等等"], for: batch)
        XCTAssertTrue(try result.next(in: original).isEmpty)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try await SRTExport.write(result.cues, title: "双语字幕_测试", into: folder)
        XCTAssertEqual(try TimelineNotes.parse(Data(contentsOf: file)), [
            NoteCue(start: 0.125, end: 1.245, text: "A\n<b> & C\n甲\n乙"),
            NoteCue(start: 0.125, end: 1.5, text: "Wait\n等一下"),
            NoteCue(start: 3600, end: 3601.75, text: "Wait\n等等")
        ])
        XCTAssertEqual(original[0].text, "A\n<b> & C")
        XCTAssertEqual(BilingualSubtitles.timestamp(3599.9996), "01:00:00.000")
    }

    func testOnlyCommittedBatchesAdvanceRetryAndStaleResultsAreRejected() throws {
        let original = (0..<14).map { NoteCue(start: Double($0), text: "Hi") }
        var result = BilingualSubtitles()
        let first = try result.next(in: original)
        XCTAssertEqual(first.count, 12)
        let translations = Array(repeating: "你好", count: first.count)
        try result.append(translations, for: first)
        XCTAssertThrowsError(try result.append(translations, for: first))
        let next = try result.next(in: original)
        for invalid in [["一"], ["一", " "], ["一", "二\0"]] {
            XCTAssertThrowsError(try result.append(invalid, for: next))
            XCTAssertEqual(try result.next(in: original).startIndex, 12)
        }
        try result.append(["十三", "十四"], for: next)
        XCTAssertEqual(result.cues.last, NoteCue(start: 13, text: "Hi\n十四"))
    }

    func testByteLimitSplitsBatchAndOversizedLineFailsWithoutLosingProgress() throws {
        let original = [NoteCue(start: 0, text: "第一条"),
                        NoteCue(start: 1, text: String(repeating: "x", count: 8193))]
        var result = BilingualSubtitles()
        let batch = try result.next(in: original)
        XCTAssertEqual(batch.count, 1)
        try result.append(["First"], for: batch)
        XCTAssertThrowsError(try result.next(in: original))
        XCTAssertEqual(result.cues.count, 1)
    }

    func testCancelledTranslationDoesNotPublishLateResults() async throws {
        let original = [NoteCue(start: 0, text: "Hello")]
        let job = Task {
            var result = BilingualSubtitles()
            let batch = try result.next(in: original)
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try result.append(["你好"], for: batch)
                XCTFail("已取消的翻译不能写回")
            } catch is CancellationError {}
            return result.cues
        }
        let output = try await job.value
        XCTAssertTrue(output.isEmpty)
    }
}
