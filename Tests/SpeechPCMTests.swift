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
