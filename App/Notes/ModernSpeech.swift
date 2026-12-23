import AVFoundation
import Speech

enum ModernSpeech {
    enum Status: Equatable, Sendable {
        case unavailable, supported, downloading, installed
    }

    static func status(locale: Locale) async -> Status {
        guard #available(iOS 26.0, *), let module = await transcriber(for: locale) else {
            return .unavailable
        }
        return await status(of: module)
    }

    // Only an explicit download action may obtain an asset installation request.
    static func install(locale: Locale, onProgress: @escaping @MainActor (Progress) -> Void) async throws {
        try Task.checkCancellation()
        guard #available(iOS 26.0, *), let module = await transcriber(for: locale) else {
            throw MediaFailure("需要 iOS 26 和支持所选语言的设备才能安装语音包。")
        }
        try Task.checkCancellation()
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                let progress = request.progress
                try Task.checkCancellation()
                await onProgress(progress)
                try await withTaskCancellationHandler {
                    try Task.checkCancellation()
                    try await request.downloadAndInstall()
                } onCancel: {
                    progress.cancel()
                }
            }
        } catch {
            try Task.checkCancellation()
            // Asset installation is system-managed and can outlive the first attempt.
            switch await status(of: module) {
            case .installed: return
            case .downloading: throw MediaFailure("系统仍在下载语音包，请稍后查看安装状态。")
            case .unavailable: throw MediaFailure("当前设备无法安装所选语言的语音包。")
            case .supported:
                throw MediaFailure("未能安装语音包。请检查网络和可用空间，系统也会限制可保留的语言数量。")
            }
        }
        try Task.checkCancellation()
        guard await status(of: module) == .installed else {
            throw MediaFailure("语音包尚未就绪，请稍后查看安装状态。")
        }
    }

    /// A nil result selects the legacy on-device recognizer. Analysis itself
    /// never requests downloads or sends the media to a remote recognizer.
    static func transcribeIfInstalled(_ asset: AVURLAsset, interval: CMTimeRange, locale: Locale,
                                      progress: Progress) async throws -> [NoteCue]? {
        guard #available(iOS 26.0, *), let module = await transcriber(for: locale),
              await status(of: module) == .installed else { return nil }
        try Task.checkCancellation()
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let file = folder.url.appendingPathComponent("audio.m4a")
        let audio: AVAudioFile
        do {
            // Use the same checked audio range for movies and audio-only inputs.
            // A single continuous file preserves speech across sentence boundaries.
            try await MediaVideo.audio(asset, to: file, range: interval)
            try Task.checkCancellation()
            audio = try AVAudioFile(forReading: file)
        } catch {
            try Task.checkCancellation()
            throw MediaFailure("无法提取音轨，请检查音视频格式和可用空间。")
        }
        return try await analyze(audio, using: module, interval: interval, progress: progress)
    }

    @available(iOS 26.0, *)
    private static func transcriber(for locale: Locale) async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable else { return nil }
        var match = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        // A near-equivalent zh-CN result is not Cantonese. Some releases
        // identify that locale by its separate language code, yue.
        if locale.language.languageCode?.identifier == "zh", locale.region?.identifier == "HK",
           match?.region?.identifier != "HK" {
            match = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "yue-HK"))
        }
        guard let supported = match, LocalTranscription.accepts(supported, for: locale) else { return nil }
        return SpeechTranscriber(locale: supported, preset: .transcription)
    }

    @available(iOS 26.0, *)
    private static func status(of module: SpeechTranscriber) async -> Status {
        switch await AssetInventory.status(forModules: [module]) {
        case .unsupported: return .unavailable
        case .supported: return .supported
        case .downloading: return .downloading
        case .installed: return .installed
        @unknown default: return .unavailable
        }
    }

    @available(iOS 26.0, *)
    private static func analyze(_ file: AVAudioFile, using module: SpeechTranscriber,
                                interval: CMTimeRange, progress: Progress) async throws -> [NoteCue] {
        let analyzer = SpeechAnalyzer(modules: [module])
        let duration = interval.duration.seconds
        progress.totalUnitCount = Int64(ceil(duration * 1000))
        progress.completedUnitCount = 0
        var cues = [NoteCue]()
        do {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                let results = module.results
                try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                for try await result in results {
                    try Task.checkCancellation()
                    guard result.isFinal else { continue }
                    let end = result.range.end.seconds
                    if end.isFinite, end > 0 {
                        progress.completedUnitCount = max(progress.completedUnitCount, Int64(min(end, duration) * 1000))
                    }
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let start = result.range.start.seconds
                    guard start.isFinite, start >= 0, start < duration else {
                        throw MediaFailure("系统未返回有效的语音时间戳，请重试或导入字幕。")
                    }
                    // AVAudioFile starts at zero, even if the movie's audio track starts later.
                    cues.append(NoteCue(start: interval.start.seconds + start, text: text))
                }
                try Task.checkCancellation()
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            try Task.checkCancellation()
            if let failure = error as? MediaFailure { throw failure }
            throw MediaFailure("本机语音转写中断。请检查语音包状态并保持应用在前台重试。")
        }
        guard !cues.isEmpty else {
            throw MediaFailure("没有识别出人声，请检查所选语言和音轨，或改用字幕。")
        }
        progress.completedUnitCount = progress.totalUnitCount
        return cues
    }
}
