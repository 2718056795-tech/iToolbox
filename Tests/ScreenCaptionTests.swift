import Foundation
import XCTest
@testable import ToolboxCore
#if os(macOS)
import AVFoundation
import Vision
#endif

final class ScreenCaptionTests: XCTestCase {
    func testWindowsPreserveAudioLeadInAndStopAtVideoEnd() throws {
        let samples = try ScreenCaptions.windows(start: 1.25, end: 2.4)
        XCTAssertEqual(samples.map(\.start), [1.25, 1.75, 2.25])
        XCTAssertEqual(samples.map(\.end), [1.75, 2.25, 2.4])
        XCTAssertEqual(samples.map(\.midpoint), [1.5, 2.0, 2.325])
        XCTAssertTrue(samples.allSatisfy { $0.start < $0.midpoint && $0.midpoint < $0.end })
        XCTAssertEqual(try ScreenCaptions.windows(start: 0, end: 1_800).count, 3_600)
        let tail = try ScreenCaptions.windows(start: 0.1, end: 1.10001)
        XCTAssertEqual(tail.count, 2)
        XCTAssertEqual(tail.last?.end, 1.10001)
        for end in [-1, 0, Double.nan, .infinity, 1_800.1] {
            XCTAssertThrowsError(try ScreenCaptions.windows(start: 0, end: end))
        }
        XCTAssertThrowsError(try ScreenCaptions.windows(start: -1, end: 2))
        XCTAssertThrowsError(try ScreenCaptions.windows(start: 2, end: 1))
    }

    func testBilingualRowsPreserveOrderAndDiscardNoise() {
        let lines: [ScreenCaptions.Line] = [
            .init(text: "GARDEN", box: CGRect(x: 0.5, y: 0.10, width: 0.24, height: 0.04)),
            .init(text: " 海上花园 ", box: CGRect(x: 0.25, y: 0.20, width: 0.5, height: 0.04)),
            .init(text: "OCEAN", box: CGRect(x: 0.25, y: 0.09, width: 0.20, height: 0.04)),
            .init(text: "---", box: CGRect(x: 0.25, y: 0.03, width: 0.2, height: 0.04)),
            .init(text: "无效", box: .zero)
        ]
        XCTAssertEqual(ScreenCaptions.arrange(lines), "海上花园\nOCEAN GARDEN")
    }

    func testMergeAdjacentOCRVariantsWithoutChangingNumbersOrSpanningSilence() throws {
        let samples = try ScreenCaptions.windows(start: 0, end: 3.2)
        var timeline = ScreenCaptions()
        let text = ["开 始 １", "开始1", "开始2", "", "开始2", "Yes!", "Yes?"]
        for (index, window) in samples.enumerated() {
            try timeline.append(text[index], confidence: index == 1 ? 1 : 0.8, window: window)
        }
        XCTAssertEqual(timeline.cues, [
            NoteCue(start: 0, end: 1, text: "开始1"),
            NoteCue(start: 1, end: 1.5, text: "开始2"),
            NoteCue(start: 2, end: 2.5, text: "开始2"),
            NoteCue(start: 2.5, end: 3, text: "Yes!"),
            NoteCue(start: 3, end: 3.2, text: "Yes?")
        ])
    }

    #if os(macOS)
    func testSilentMovieToEditableTimelineAndSRT() async throws {
        // Two white text cards on black. No audio, metadata subtitles or
        // external resources. Only bundled by the UI-test target.
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("UITests/Video/ITBCaptions.mp4")
        let movie = AVURLAsset(url: file)
        let audio = try await movie.loadTracks(withMediaType: .audio)
        XCTAssertTrue(audio.isEmpty)
        let (image, _) = try await AVAssetImageGenerator(asset: movie).image(at: .zero)
        let probe = VNRecognizeTextRequest()
        probe.recognitionLevel = .accurate
        probe.recognitionLanguages = ["en-US"]
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([probe])
        } catch {
            throw XCTSkip("Mac 无法在已解码的标准画面上启动 Vision 识别。\(error.localizedDescription)")
        }
        let tracker = Progress(totalUnitCount: -1)
        let reading = try await ScreenCaptionReader.read(file, area: .bottom, progress: tracker)
        XCTAssertNil(reading.interruption)
        XCTAssertEqual(tracker.completedUnitCount, 4)
        XCTAssertEqual(tracker.fractionCompleted, 1)
        XCTAssertEqual(reading.cues.map(\.start), [0, 1])
        XCTAssertEqual(reading.cues.compactMap(\.end), [1, 2])
        let note = try TimelineNotes.markdown(reading.cues, title: "字幕", source: nil)
        let compact = note.uppercased().filter(\.isLetter)
        XCTAssertTrue(compact.contains("OCEANGARDEN"), note)
        XCTAssertTrue(compact.contains("SUMMERLIGHT"), note)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = try await SRTExport.write(reading.cues, title: "字幕", into: folder)
        XCTAssertEqual(try TimelineNotes.parse(Data(contentsOf: output)), reading.cues)
    }

    func testRejectRemoteVideoAndRespectCancellation() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/video.mp4"))
        let tracker = Progress(totalUnitCount: -1)
        do {
            _ = try await ScreenCaptionReader.read(url, area: .full, progress: tracker)
            XCTFail("不应读取远程文件")
        } catch is ScreenCaptions.Failure {}
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await ScreenCaptionReader.read(url, area: .middle, progress: tracker)
        }
        do {
            try await task.value
            XCTFail("已取消的任务不应继续解码")
        } catch is CancellationError {}
    }
    #endif
}
