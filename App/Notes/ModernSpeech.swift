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

    /// Supply the analyzer with a short, local, explicitly matched PCM file.
    /// Downloads are only ever requested by install(), never by transcription.
    static func transcribeIfInstalled(_ url: URL, part: SpeechBatch.Part, locale: Locale,
                                      progress: Progress) async throws -> [NoteCue]? {
        guard #available(iOS 26.0, *), let module = await transcriber(for: locale),
              await status(of: module) == .installed else { return nil }
        try Task.checkCancellation()
        let file = try AVAudioFile(forReading: url)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [module], considering: file.processingFormat
        ) else { throw SpeechPartFailure("语音包未提供兼容的识别格式。") }
        let pcm = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: pcm) }
        let input: AVAudioFile
        do {
            input = try SpeechPCM.convert(file, to: format, at: pcm)
        } catch {
            try Task.checkCancellation()
            throw SpeechPartFailure("音轨未能转换为识别器支持的声音格式。")
        }
        return try await analyze(input, using: module, part: part, progress: progress)
    }

    @available(iOS 26.0, *)
    private static func transcriber(for locale: Locale) async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable else { return nil }
        var match = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        // A near-equivalent zh-CN result is not Cantonese. Some releases
        // identify that locale by its separate language code, yue.
        if locale.language.languageCode?.identifier == "zh", locale.region?.identifier == "HK",
           match.map({ SpeechInput.accepts($0, for: locale) }) != true {
            match = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "yue-HK"))
        }
        guard let supported = match, SpeechInput.accepts(supported, for: locale) else { return nil }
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
                                part: SpeechBatch.Part, progress: Progress) async throws -> [NoteCue] {
        let analyzer = SpeechAnalyzer(modules: [module])
        let duration = part.duration
        progress.totalUnitCount = Int64(ceil(duration * 1000))
        progress.completedUnitCount = 0
        var cues = [NoteCue]()
        let deadline = ContinuousClock.now.advanced(by: .seconds(90))
        let timeout = Task {
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            if !Task.isCancelled { await analyzer.cancelAndFinishNow() }
        }
        defer { timeout.cancel() }
        do {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await analyzer.prepareToAnalyze(in: file.processingFormat)
                try Task.checkCancellation()
                let results = module.results
                try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                for try await result in results {
                    try Task.checkCancellation()
                    guard result.isFinal else { continue }
                    let end = result.range.end.seconds
                    if end.isFinite, end > 0 {
                        // The final result can precede a stream error. Complete the child
                        // only after the analyzer has finished without an error.
                        let elapsed = min(progress.totalUnitCount - 1, Int64(min(end, duration) * 1000))
                        progress.completedUnitCount = max(progress.completedUnitCount, elapsed)
                    }
                    if let cue = try SpeechInput.cue(String(result.text.characters),
                                                     start: result.range.start.seconds, end: end, duration: duration,
                                                     audioOffset: part.start) {
                        cues.append(cue)
                    }
                }
                try Task.checkCancellation()
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            try Task.checkCancellation()
            if ContinuousClock.now >= deadline { throw SpeechPartFailure("本段语音识别超时。", recovered: cues) }
            if let failure = error as? SpeechInput.InvalidTime {
                throw SpeechPartFailure(failure.localizedDescription, recovered: cues)
            }
            // Do not expose framework error descriptions. They may include
            // local filenames, or contain fragments from an untrusted link.
            let issue = error as NSError
            if issue.domain == "kAFAssistantErrorDomain", issue.code == 1110, cues.isEmpty { return [] }
            throw SpeechPartFailure("系统转写服务中断（代码 \(issue.code)）。", recovered: cues)
        }
        guard ContinuousClock.now < deadline else {
            throw SpeechPartFailure("本段语音识别超时。", recovered: cues)
        }
        // A silent result can trigger a second local engine. Leave final
        // progress accounting to SpeechBatch until no more work is needed.
        return cues
    }
}
