import AVFoundation
import Foundation

/// One verified model per batch. Never suspend while using the context or
/// reading its borrowed segment strings, even when the actor is reentered.
actor WhisperEngine {
    private final class Model {
        let handle: OpaquePointer

        init?(url: URL) {
            guard url.isFileURL, let handle = url.withUnsafeFileSystemRepresentation({
                itb_whisper_create($0)
            }) else { return nil }
            self.handle = handle
        }

        deinit { itb_whisper_free(handle) }
    }

    private let modelURL: URL
    private var model: Model?
    private static let rate = 16_000.0

    init(modelURL: URL) {
        self.modelURL = modelURL
    }

    func transcribe(_ url: URL, part: SpeechBatch.Part, locale: Locale,
                    progress: Progress) async throws -> [NoteCue] {
        try await withTaskCancellationHandler {
            try checkCancellation(progress)
            guard let language = locale.language.languageCode?.identifier,
                  ["zh", "en", "ja"].contains(language),
                  !(language == "zh" && locale.region?.identifier == "HK") else {
                throw SpeechPartFailure("此 Whisper 模型不支持所选语言，请使用系统语音包。", stop: true)
            }
            // The system analyzer may already have progressed in milliseconds.
            // Reset the numerator before switching units, or the parent could finish twice.
            progress.completedUnitCount = 0
            progress.totalUnitCount = 100
            let buffer: AVAudioPCMBuffer
            do {
                buffer = try audio(url, duration: part.duration)
            } catch {
                try checkCancellation(progress)
                throw SpeechPartFailure("音频未能完整转换为 Whisper 需要的单声道格式。")
            }
            try checkCancellation(progress)
            guard let channel = buffer.floatChannelData?[0] else {
                throw SpeechPartFailure("无法读取本段音频。")
            }
            let cues = try withExtendedLifetime(buffer) {
                let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
                return try recognize(samples, part: part, language: language, progress: progress)
            }
            try checkCancellation(progress)
            progress.completedUnitCount = 100
            return cues
        } onCancel: {
            progress.cancel()
        }
    }

    private func checkCancellation(_ progress: Progress) throws {
        try Task.checkCancellation()
        if progress.isCancelled { throw CancellationError() }
    }

    private func audio(_ url: URL, duration: TimeInterval) throws -> AVAudioPCMBuffer {
        guard url.isFileURL, let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1)
        else { throw SpeechPCM.Failure.invalidFormat }
        let pcm = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: pcm) }
        let input = try SpeechPCM.convert(AVAudioFile(forReading: url), to: format, at: pcm)
        // SpeechBatch limits clips to 45 s. Allow a little AAC rounding, but
        // don't treat an unexpectedly truncated decode as a finished segment.
        guard input.length > 0, input.length <= 46 * 16_000,
              abs(Double(input.length) / Self.rate - duration) < 0.25,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length))
        else { throw SpeechPCM.Failure.conversion }
        try input.read(into: buffer)
        guard Int64(buffer.frameLength) == input.length else { throw SpeechPCM.Failure.conversion }
        return buffer
    }

    private func recognize(_ samples: UnsafeBufferPointer<Float>, part: SpeechBatch.Part,
                           language: String, progress: Progress) throws -> [NoteCue] {
        // Don't let the model decode digital silence, including silent spans
        // at the end of an otherwise audible clip. Keep very quiet speech.
        guard samples.allSatisfy({ $0.isFinite }) else { throw SpeechPartFailure("本段音频采样异常。") }
        let audible: (Float) -> Bool = { abs($0) > 0.0001 }
        guard samples.contains(where: audible) else { return [] }
        if model == nil { model = Model(url: modelURL) }
        try checkCancellation(progress)
        guard let model else {
            throw SpeechPartFailure("无法载入 Whisper 模型，请检查模型文件和可用内存。", stop: true)
        }

        let callbacks = ITBWhisperCallbacks(
            userData: Unmanaged.passUnretained(progress).toOpaque(),
            cancelled: { data in
                guard let data else { return true }
                return Unmanaged<Progress>.fromOpaque(data).takeUnretainedValue().isCancelled
            },
            progress: { data, percent in
                guard let data else { return }
                let progress = Unmanaged<Progress>.fromOpaque(data).takeUnretainedValue()
                progress.completedUnitCount = Int64(min(99, max(0, percent)))
            }
        )
        let count = itb_whisper_run(model.handle, samples.baseAddress, Int32(samples.count), language, callbacks)
        try checkCancellation(progress)
        guard count >= 0 else { throw SpeechPartFailure("Whisper 识别中断，请重试本段。") }
        var cues = [NoteCue]()
        for index in 0..<count {
            var start = 0.0, end = 0.0
            guard let raw = itb_whisper_segment(model.handle, index, &start, &end),
                  let text = String(validatingCString: raw)?.trimmingCharacters(in: .whitespacesAndNewlines)
            else { throw SpeechPartFailure("无法读取 Whisper 识别结果。", recovered: cues) }
            end = min(end, part.duration)
            guard !text.isEmpty, start >= 0, start < end else { continue }
            let first = min(Int(start * Self.rate), samples.count)
            let limit = min(Int(end * Self.rate), samples.count)
            guard samples[first..<limit].contains(where: audible) else { continue }
            cues.append(NoteCue(start: part.start + start, end: part.start + end, text: text))
        }
        return cues
    }
}
