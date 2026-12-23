#if canImport(AVFoundation)
import AVFoundation
import Foundation

enum SpeechPCM {
    enum Failure: Error { case invalidFormat, conversion, empty }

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
