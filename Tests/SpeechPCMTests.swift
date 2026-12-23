#if canImport(AVFoundation)
import AVFoundation
import XCTest
@testable import ToolboxCore

final class SpeechPCMTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    /// The right channel alone carries a 440 Hz tone. Taking only the left
    /// channel would produce the correct number of frames, all silent.
    private func stereoFile(compressed: Bool = false) throws -> AVAudioFile {
        let url = folder.appendingPathComponent(compressed ? "source.m4a" : "source.caf")
        try autoreleasepool {
            let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100,
                                                    channels: 2, interleaved: true))
            let settings: [String: Any] = compressed ? [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 96_000
            ] : format.settings
            let writer = try AVAudioFile(forWriting: url, settings: settings)
            defer { if #available(iOS 18, macOS 15, *) { writer.close() } }
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 2048))
            let channels = try XCTUnwrap(buffer.floatChannelData)
            var position = 0
            let frames = 44_100 * 2 + 713
            while position < frames {
                let count = min(frames - position, Int(buffer.frameCapacity))
                buffer.frameLength = AVAudioFrameCount(count)
                for index in 0..<count {
                    channels[0][index] = 0
                    channels[1][index] = Float(0.6 * sin(2 * Double.pi * 440 * Double(position + index) / 44_100))
                }
                try writer.write(from: buffer)
                position += count
            }
        }
        return try AVAudioFile(forReading: url)
    }

    private func verify(_ target: AVAudioCommonFormat, interleaved: Bool, compressed: Bool) throws {
        let file = try stereoFile(compressed: compressed)
        file.framePosition = 12_000
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: target, sampleRate: 16_000,
                                                channels: 1, interleaved: interleaved))
        let url = folder.appendingPathComponent("speech.caf")
        let audio = try SpeechPCM.convert(file, to: format, at: url)
        XCTAssertEqual(audio.framePosition, 0)
        XCTAssertEqual(audio.processingFormat.sampleRate, 16_000)
        XCTAssertEqual(audio.processingFormat.channelCount, 1)
        XCTAssertEqual(audio.processingFormat.commonFormat, target)
        XCTAssertEqual(audio.processingFormat.isInterleaved, format.isInterleaved)
        XCTAssertEqual(audio.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatLinearPCM)
        let seconds = Double(audio.length) / 16_000
        XCTAssertEqual(seconds, Double(file.length) / 44_100, accuracy: compressed ? 0.06 : 0.01)
        let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 1024))
        var energy = 0.0
        var count = 0
        while count < audio.length {
            try audio.read(into: samples)
            guard samples.frameLength > 0 else { return XCTFail("音频提前结束") }
            if target == .pcmFormatInt16 {
                let values = try XCTUnwrap(samples.int16ChannelData)[0]
                for i in 0..<Int(samples.frameLength) {
                    let value = Double(values[i]) / 32_768
                    energy += value * value
                }
            } else {
                let values = try XCTUnwrap(samples.floatChannelData)[0]
                for i in 0..<Int(samples.frameLength) { energy += Double(values[i] * values[i]) }
            }
            count += Int(samples.frameLength)
        }
        XCTAssertEqual(Int64(count), audio.length)
        let rms = (energy / Double(count)).squareRoot()
        XCTAssertGreaterThan(rms, 0.08)
        XCTAssertLessThan(rms, 0.55)
    }

    func testStereoPCMToMonoInt16() throws {
        try verify(.pcmFormatInt16, interleaved: true, compressed: false)
    }

    func testStereoAACToMonoFloat32() throws {
        try verify(.pcmFormatFloat32, interleaved: false, compressed: true)
    }

    private func verifyWhisper(_ url: URL, duration: TimeInterval) throws {
        let buffer = try SpeechPCM.whisperAudio(url, duration: duration)
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        XCTAssertEqual(buffer.format.channelCount, 1)
        XCTAssertEqual(buffer.format.commonFormat, .pcmFormatFloat32)
        XCTAssertFalse(buffer.format.isInterleaved)
        XCTAssertEqual(Double(buffer.frameLength) / 16_000, duration, accuracy: 0.12)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0],
                                          count: Int(buffer.frameLength))
        defer { withExtendedLifetime(buffer) {} }
        XCTAssertTrue(samples.allSatisfy { $0.isFinite })
        let rms = (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
        XCTAssertGreaterThan(rms, 0.06)
        XCTAssertLessThan(rms, 0.55)
        XCTAssertTrue(samples.suffix(16_000).contains { abs($0) > 0.05 }, "末段音频未完整读入")
    }

    #if os(macOS)
    // Read the exact UI test recording from the checkout. It stays out of the
    // package's resources and out of every production bundle.
    private func recording() throws -> URL {
        let original = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("UITests/Audio/ITBSpeech.m4a")
        let copy = folder.appendingPathComponent(original.lastPathComponent)
        try FileManager.default.copyItem(at: original, to: copy)
        return copy
    }

    func testWhisperReadsMonoAACRecording() throws {
        let url = try recording()
        let input = try AVAudioFile(forReading: url)
        XCTAssertEqual(input.processingFormat.sampleRate, 16_000)
        XCTAssertEqual(input.processingFormat.channelCount, 1)
        try verifyWhisper(url, duration: 4.02)
        XCTAssertThrowsError(try SpeechPCM.whisperAudio(url, duration: 3))
        XCTAssertThrowsError(try SpeechPCM.whisperAudio(url, duration: 5))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
    }

    func testWhisperReadsRecordingAfterSegmentExport() async throws {
        let url = try recording()
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetPreferPreciseDurationAndTimingKey: true,
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let audio = try await track.load(.timeRange)
        let duration = try await asset.load(.duration)
        let range = CMTimeRangeGetIntersection(CMTimeRange(start: .zero, duration: duration), otherRange: audio)
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A))
        exporter.timeRange = range
        let part = folder.appendingPathComponent("0.m4a")
        if #available(macOS 15, *) {
            try await exporter.export(to: part, as: .m4a)
        } else {
            exporter.outputURL = part
            exporter.outputFileType = .m4a
            await exporter.export()
            guard exporter.status == .completed else { return XCTFail("样音分段导出失败") }
        }
        XCTAssertEqual(range.duration.seconds, 4.02, accuracy: 0.1)
        try verifyWhisper(part, duration: range.duration.seconds)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
                       [part.lastPathComponent, url.lastPathComponent])
    }
    #endif

    func testWhisperResamplesStereoAndCleansUpAfterFailure() throws {
        let source = try stereoFile(compressed: true).url
        try verifyWhisper(source, duration: 2.016)
        XCTAssertThrowsError(try SpeechPCM.whisperAudio(source, duration: 4))
        for invalid in [0.0, -.infinity, .nan, 46] {
            XCTAssertThrowsError(try SpeechPCM.whisperAudio(source, duration: invalid))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [source.lastPathComponent])
    }

    func testCancelledWhisperReadLeavesOnlySource() async throws {
        let source = try stereoFile().url
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try SpeechPCM.whisperAudio(source, duration: 2.016)
        }
        do {
            try await task.value
            XCTFail("取消后不应返回音频")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [source.lastPathComponent])
    }

    func testRejectsInvalidDestinationAndNeverOverwrites() throws {
        let input = try stereoFile(compressed: true)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let invalid = folder.appendingPathComponent("invalid.mp3")
        XCTAssertThrowsError(try SpeechPCM.convert(input, to: format, at: invalid))
        XCTAssertFalse(FileManager.default.fileExists(atPath: invalid.path))
        let existing = folder.appendingPathComponent("existing.caf")
        XCTAssertThrowsError(try SpeechPCM.convert(input, to: input.fileFormat, at: existing))
        XCTAssertFalse(FileManager.default.fileExists(atPath: existing.path))
        let sentinel = Data("keep".utf8)
        try sentinel.write(to: existing, options: .withoutOverwriting)
        XCTAssertThrowsError(try SpeechPCM.convert(input, to: format, at: existing))
        XCTAssertEqual(try Data(contentsOf: existing), sentinel)
    }

    func testCancelledTaskLeavesOnlySource() async throws {
        let source = try stereoFile().url
        let output = folder.appendingPathComponent("cancelled.caf")
        let task = Task {
            let input = try AVAudioFile(forReading: source)
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try SpeechPCM.convert(input, to: format, at: output)
        }
        do {
            try await task.value
            XCTFail("取消操作不应产生可用文件")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [source.lastPathComponent])
    }
}
#endif
