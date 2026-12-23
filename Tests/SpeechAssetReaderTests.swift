#if os(macOS) && canImport(AVFoundation)
import AVFoundation
import XCTest
@testable import ToolboxCore

final class SpeechAssetReaderTests: XCTestCase {
    private typealias Part = SpeechBatch.Part

    private func recording(_ name: String) -> AVURLAsset {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("UITests/Audio").appendingPathComponent(name)
        return AVURLAsset(url: url, options: [
            AVURLAssetPreferPreciseDurationAndTimingKey: true,
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
    }

    private func samples(_ asset: AVAsset, _ part: Part) async throws -> [Float] {
        let buffer = try await SpeechAssetReader.whisperAudio(asset, part: part)
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        XCTAssertEqual(buffer.format.channelCount, 1)
        XCTAssertEqual(buffer.format.commonFormat, .pcmFormatFloat32)
        XCTAssertFalse(buffer.format.isInterleaved)
        XCTAssertEqual(Double(buffer.frameLength) / 16_000, part.duration, accuracy: 0.1)
        let channel = try XCTUnwrap(buffer.floatChannelData)[0]
        let result = withExtendedLifetime(buffer) {
            Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        XCTAssertTrue(result.allSatisfy { $0.isFinite })
        return result
    }

    private func rms(_ samples: ArraySlice<Float>) -> Double {
        let energy = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return (energy / Double(samples.count)).squareRoot()
    }

    private func verifyRecording(_ name: String, duration: Double, expectedRMS: Double) async throws {
        let asset = recording(name)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let audio = try await track.load(.timeRange)
        let length = try await asset.load(.duration)
        let range = CMTimeRangeGetIntersection(CMTimeRange(start: .zero, duration: length), otherRange: audio)
        XCTAssertEqual(range.duration.seconds, duration, accuracy: 0.1)
        let part = Part(index: 0, start: range.start.seconds, duration: range.duration.seconds)
        let values = try await samples(asset, part)
        XCTAssertEqual(rms(values[...]), expectedRMS, accuracy: expectedRMS * 0.3)
        XCTAssertTrue(values.suffix(16_000).contains { abs($0) > 0.1 }, "末句人声丢失")
    }

    func testMonoAACWithEditList() async throws {
        try await verifyRecording("ITBSpeech.m4a", duration: 4.02, expectedRMS: 0.148)
    }

    func testStereoMovieRetainsVoiceFromRightChannel() async throws {
        // The 44.1 kHz movie has silence on the left and the same recording
        // on the right. Averaging both channels should halve its amplitude.
        try await verifyRecording("ITBSpeechVideo.mp4", duration: 4, expectedRMS: 0.074)
    }

    func testEqualLengthPartsUseTheirOwnStartTimes() async throws {
        for name in ["ITBSpeech.m4a", "ITBSpeechVideo.mp4"] {
            let asset = recording(name)
            // The first clip starts in silence, the second during speech.
            // Stay clear of the AAC edit list's last packet on both assets.
            let first = try await samples(asset, Part(index: 0, start: 0, duration: 0.84))
            let last = try await samples(asset, Part(index: 1, start: 3.1, duration: 0.84))
            XCTAssertLessThan(rms(first.prefix(1_280)), 0.02, name)
            XCTAssertGreaterThan(rms(first.suffix(2_400)), 0.035, name)
            XCTAssertGreaterThan(rms(last.prefix(2_400)), 0.07, name)
            XCTAssertLessThan(rms(last.suffix(1_280)), 0.02, name)
        }
    }

    private func expectFailure(_ asset: AVAsset, _ part: Part) async {
        do {
            _ = try await SpeechAssetReader.whisperAudio(asset, part: part)
            XCTFail("接受了无效的音轨或时段 \(part)")
        } catch is CancellationError {
            XCTFail("无效输入不应报取消")
        } catch {}
    }

    func testRejectsInvalidOrTruncatedParts() async {
        let asset = recording("ITBSpeechVideo.mp4")
        let ranges: [(Double, Double)] = [
            (-1, 1), (.nan, 1), (.infinity, 1), (0, 0), (0, -1), (0, .nan), (0, .infinity),
            (0, 45.01), (3.5, 1), (5, 1)
        ]
        for (start, duration) in ranges {
            await expectFailure(asset, Part(index: 0, start: start, duration: duration))
        }
    }

    func testRejectsMovieWithoutAudioTrack() async throws {
        let asset = recording("ITBSpeechVideo.mp4")
        let video = try await asset.loadTracks(withMediaType: .video)
        let composition = AVMutableComposition()
        let track = try XCTUnwrap(composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600))
        try track.insertTimeRange(range, of: XCTUnwrap(video.first), at: .zero)
        await expectFailure(composition, Part(index: 0, start: 0, duration: 1))
    }

    func testCancelledRequestThrowsCancellationError() async throws {
        let url = recording("ITBSpeech.m4a").url
        let task = Task {
            let asset = AVURLAsset(url: url)
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await SpeechAssetReader.whisperAudio(asset, part: Part(index: 0, start: 0, duration: 1))
        }
        do {
            try await task.value
            XCTFail("取消后不应返回音频")
        } catch is CancellationError {}
    }
}
#endif
