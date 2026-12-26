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

    init(modelURL: URL) {
        self.modelURL = modelURL
    }

    /// Load the verified model before the user starts a recording, so the
    /// first transcription is not also waiting on a cold model read.
    func prepare() throws {
        if model == nil { model = Model(url: modelURL) }
        guard model != nil else {
            ImportTrace.mark("whisper-load-failed")
            throw SpeechPartFailure("无法载入 Whisper 模型，请检查模型文件和可用内存。", stop: true)
        }
        ImportTrace.mark("whisper-loaded")
    }

    func transcribe(_ buffer: AVAudioPCMBuffer, part: SpeechBatch.Part, locale: Locale,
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
            guard buffer.format.sampleRate == SpeechInput.whisperRate, buffer.format.channelCount == 1,
                  buffer.format.commonFormat == .pcmFormatFloat32, buffer.frameLength > 0,
                  let channel = buffer.floatChannelData?[0] else {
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

    private func recognize(_ samples: UnsafeBufferPointer<Float>, part: SpeechBatch.Part,
                           language: String, progress: Progress) throws -> [NoteCue] {
        // Don't let the model decode digital silence, including silent spans
        // at the end of an otherwise audible clip. Keep very quiet speech.
        guard samples.allSatisfy({ $0.isFinite }) else { throw SpeechPartFailure("本段音频采样异常。") }
        guard samples.contains(where: SpeechInput.audible) else { return [] }
        if model == nil { model = Model(url: modelURL) }
        try checkCancellation(progress)
        guard let model else {
            ImportTrace.mark("whisper-load-failed")
            throw SpeechPartFailure("无法载入 Whisper 模型，请检查模型文件和可用内存。", stop: true)
        }
        ImportTrace.mark("whisper-loaded")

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
        guard count >= 0 else {
            // Never reuse interrupted decoder state for the next segment.
            self.model = nil
            switch count {
            case -2: ImportTrace.mark("whisper-features-failed")
            case -6: ImportTrace.mark("whisper-encoder-failed")
            case -7: ImportTrace.mark("whisper-cache-failed")
            case -8, -9: ImportTrace.mark("whisper-decoder-failed")
            default: ImportTrace.mark("whisper-run-failed")
            }
            throw SpeechPartFailure("Whisper 识别中断，请重试本段。")
        }
        ImportTrace.mark("whisper-decoded")
        var cues = [NoteCue]()
        for index in 0..<count {
            var start = 0.0, end = 0.0
            guard let raw = itb_whisper_segment(model.handle, index, &start, &end),
                  let text = String(validatingCString: raw)?.trimmingCharacters(in: .whitespacesAndNewlines)
            else { throw SpeechPartFailure("无法读取 Whisper 识别结果。", recovered: cues) }
            end = min(end, part.duration)
            guard !text.isEmpty, let span = SpeechInput.whisperWindow(samples, start: start, end: end) else { continue }
            cues.append(NoteCue(start: part.start + span.lowerBound, end: part.start + span.upperBound, text: text))
        }
        return cues
    }
}
