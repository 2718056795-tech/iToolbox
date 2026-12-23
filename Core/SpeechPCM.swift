#if canImport(AVFoundation)
import AVFoundation
import Foundation

enum SpeechPCM {
    enum Failure: Error { case invalidFormat, conversion, empty, fileOpen, read, overrun, truncated }

    /// Whisper needs contiguous mono Float32. A SpeechBatch part is at most
    /// 45 seconds, so even the longest decoded buffer stays below 3 MB.
    static func whisperAudio(_ url: URL, duration: TimeInterval) throws -> AVAudioPCMBuffer {
        try Task.checkCancellation()
        guard url.isFileURL, duration.isFinite, duration > 0, duration <= 45 else { throw Failure.invalidFormat }
        let source: AVAudioFile
        do {
            source = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch { throw Failure.fileOpen }
        let format = source.processingFormat
        guard format.sampleRate.isFinite, format.sampleRate > 0, source.length > 0,
              Double(source.length) / format.sampleRate <= 46 else { throw Failure.conversion }
        let rate = SpeechInput.whisperRate
        // AVAudioFile already decodes AAC into Float32. In particular, a
        // 16 kHz voice memo needs neither an identity converter nor a CAF.
        if format.sampleRate == rate, format.channelCount == 1, format.commonFormat == .pcmFormatFloat32,
           !format.isInterleaved {
            return try readWhisper(source, duration: duration)
        }
        guard let target = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
            throw Failure.invalidFormat
        }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
        let converted = try convert(source, to: target, at: temporary)
        defer {
            if #available(iOS 18, macOS 15, *) { converted.close() }
            try? FileManager.default.removeItem(at: temporary)
        }
        return try readWhisper(converted, duration: duration)
    }

    private static func readWhisper(_ input: AVAudioFile, duration: TimeInterval) throws -> AVAudioPCMBuffer {
        try Task.checkCancellation()
        // AAC padding and container edits can make the reported length differ
        // from the decoded length. Bound the allocation by the requested span.
        let tolerance = 0.25
        let rate = SpeechInput.whisperRate
        let limit = Int(ceil((duration + tolerance) * rate))
        let format = input.processingFormat
        guard let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(limit)),
              let output = result.floatChannelData?[0],
              let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw Failure.invalidFormat
        }
        var written = 0
        let reported = input.length
        while input.framePosition < reported {
            try Task.checkCancellation()
            block.frameLength = 0
            do { try input.read(into: block, frameCount: block.frameCapacity) }
            catch { throw Failure.read }
            let count = Int(block.frameLength)
            if count == 0 { break }
            guard count <= limit - written, let samples = block.floatChannelData?[0] else {
                throw Failure.overrun
            }
            output.advanced(by: written).update(from: samples, count: count)
            written += count
        }
        try Task.checkCancellation()
        guard written > 0 else { throw Failure.empty }
        guard abs(Double(written) / rate - duration) < tolerance else { throw Failure.truncated }
        result.frameLength = AVAudioFrameCount(written)
        return result
    }

    /// Convert the entire file, including any buffered tail in the resampler.
    /// The caller owns the input exclusively until this function returns.
    static func convert(_ input: AVAudioFile, to target: AVAudioFormat, at output: URL) throws -> AVAudioFile {
        try Task.checkCancellation()
        guard output.isFileURL, output.pathExtension.lowercased() == "caf",
              target.commonFormat != .otherFormat, target.channelCount > 0,
              target.sampleRate.isFinite, target.sampleRate > 0 else { throw Failure.invalidFormat }
        guard input.length > 0 else { throw Failure.empty }
        let files = FileManager.default
        guard !files.fileExists(atPath: output.path) else { throw CocoaError(.fileWriteFileExists) }

        // AVAudioFile(forWriting:) silently overwrites existing files. Give it
        // a private staging directory and publish only a completed conversion.
        let staging = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("audio.caf")
        try autoreleasepool { try write(input, to: target, at: temporary) }
        try Task.checkCancellation()
        try files.moveItem(at: temporary, to: output)
        do {
            // The default reader silently selects deinterleaved Float32.
            let result = try AVAudioFile(forReading: output, commonFormat: target.commonFormat,
                                         interleaved: target.isInterleaved)
            guard result.length > 0 else { throw Failure.empty }
            let format = result.processingFormat
            guard format.sampleRate == target.sampleRate, format.channelCount == target.channelCount,
                  format.commonFormat == target.commonFormat, format.isInterleaved == target.isInterleaved
            else { throw Failure.invalidFormat }
            try Task.checkCancellation()
            return result
        } catch {
            try? files.removeItem(at: output)
            throw error
        }
    }

    private static func write(_ input: AVAudioFile, to target: AVAudioFormat, at url: URL) throws {
        // Store interleaved PCM on disk. Use the module's precise processing
        // format in memory. Neither buffer grows with the duration of the file.
        guard let disk = AVAudioFormat(commonFormat: target.commonFormat, sampleRate: target.sampleRate,
                                       channels: target.channelCount, interleaved: true) else { throw Failure.invalidFormat }
        let writer = try AVAudioFile(forWriting: url, settings: disk.settings, commonFormat: target.commonFormat,
                                     interleaved: target.isInterleaved)
        defer { if #available(iOS 18, macOS 15, *) { writer.close() } }
        let from = input.processingFormat
        let to = writer.processingFormat
        guard let converter = AVAudioConverter(from: from, to: to),
              let source = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: 16_384),
              let destination = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 4096)
        else { throw Failure.invalidFormat }
        if from.channelCount > to.channelCount { converter.downmix = true }
        input.framePosition = 0
        let frames = input.length
        var ended = false
        while true {
            try Task.checkCancellation()
            let previous = input.framePosition
            var readError: Error?
            var conversionError: NSError?
            destination.frameLength = 0
            let state = converter.convert(to: destination, error: &conversionError) { requested, status in
                status.pointee = .endOfStream
                guard !ended, input.framePosition < frames else { return nil }
                do {
                    try Task.checkCancellation()
                    source.frameLength = 0
                    try input.read(into: source, frameCount: min(requested, source.frameCapacity))
                    guard source.frameLength > 0 else { ended = true; return nil }
                    status.pointee = .haveData
                    return source
                } catch {
                    readError = error
                    ended = true
                    return nil
                }
            }
            if let readError { throw readError }
            if let conversionError { throw conversionError }
            guard state != .error else { throw Failure.conversion }
            if destination.frameLength > 0 { try writer.write(from: destination) }
            if state == .endOfStream { return }
            guard destination.frameLength > 0 || input.framePosition > previous else { throw Failure.conversion }
        }
    }
}
#endif
