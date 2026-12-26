import AVFoundation
import Speech

enum LocalTranscription {
    /// An unfinished run keeps its own temporary source in NotesSession.
    /// Retry reads just the affected time ranges from that same local file.
    static func transcribe(_ url: URL, locale: Locale, progress: Progress,
                           resuming previous: SpeechBatch? = nil, route: SpeechRoute = .system) async throws -> SpeechBatch {
        try Task.checkCancellation()
        guard url.isFileURL, !["m3u", "m3u8"].contains(url.pathExtension.lowercased()) else {
            throw MediaFailure("请选择已下载到本机的音频或视频文件。")
        }
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetPreferPreciseDurationAndTimingKey: true,
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
        let batch: SpeechBatch
        if let previous {
            batch = previous
        } else {
            let interval = try await audioInterval(asset)
            batch = try SpeechBatch(start: interval.start.seconds, duration: interval.duration.seconds)
        }
        let whisper = try await route.context()
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        try Task.checkCancellation()
        return try await batch.processing(progress: progress) { part, child in
            // Read directly from the original movie timeline. Export only
            // when Apple Speech needs a file or the asset reader cannot decode it.
            if route.mode == .whisper {
                guard let whisper else { throw SpeechPartFailure("请先安装 Whisper 模型。", stop: true) }
                if let buffer = try await originalAudio(asset, part: part) {
                    return try await whisper.transcribe(buffer, part: part, locale: locale, progress: child)
                }
            }
            let file = folder.url.appendingPathComponent("\(part.index).m4a")
            defer { try? FileManager.default.removeItem(at: file) }
            let range = CMTimeRange(
                start: CMTime(seconds: part.start, preferredTimescale: 600_000),
                end: CMTime(seconds: part.start + part.duration, preferredTimescale: 600_000)
            )
            do {
                try await MediaVideo.audio(asset, to: file, range: range)
                ImportTrace.mark("audio-exported")
            } catch {
                try Task.checkCancellation()
                ImportTrace.mark("audio-export-failed")
                if route.mode == .automatic, let whisper, let buffer = try await originalAudio(asset, part: part) {
                    return try await whisper.transcribe(buffer, part: part, locale: locale, progress: child)
                }
                throw SpeechPartFailure("无法提取第 \(part.index + 1) 段音频，请检查文件格式和可用空间。")
            }
            try Task.checkCancellation()
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-itb-interrupted-fixture"),
               Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true {
                // Only recognition itself is simulated. The real export must
                // produce 45 seconds of audible PCM for every pending range.
                let pcm = folder.url.appendingPathComponent("\(part.index).caf")
                guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
                    throw MediaFailure("模拟器无法创建测试音频格式。")
                }
                let audio = try SpeechPCM.convert(AVAudioFile(forReading: file), to: format, at: pcm)
                guard abs(Double(audio.length) / format.sampleRate - part.duration) < 0.15,
                      let samples = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 8192),
                      let channel = samples.floatChannelData?[0] else {
                    throw MediaFailure("模拟器音轨长度异常。")
                }
                try audio.read(into: samples)
                guard (0..<Int(samples.frameLength)).contains(where: { abs(channel[$0]) > 0.03 }) else {
                    throw MediaFailure("模拟器音轨没有混入右声道。")
                }
                if part.index == 0 {
                    guard previous == nil else { throw SpeechPartFailure("重复处理已完成片段。") }
                    return [NoteCue(start: 2, text: "第一段已完成。")]
                }
                if previous == nil {
                    throw SpeechPartFailure("模拟本机识别中断。", recovered: [NoteCue(start: 47, text: "第二段临时内容。")])
                }
                return [NoteCue(start: 47, text: "第二段已补齐。")]
            }
            #endif
            if route.mode == .whisper, let whisper {
                let source = file
                let span = part
                let buffer = try await Task.detached(priority: .userInitiated) {
                    try exportedAudio(source, part: span)
                }.value
                return try await whisper.transcribe(buffer, part: part, locale: locale, progress: child)
            }
            return try await transcribePart(file, asset: asset, part: part, range: range, locale: locale, progress: child,
                                            backup: whisper)
        }
    }

    private static func originalAudio(_ asset: AVAsset, part: SpeechBatch.Part) async throws -> AVAudioPCMBuffer? {
        do {
            let audio = try await SpeechAssetReader.whisperAudio(asset, part: part)
            ImportTrace.mark("whisper-track-ready")
            return audio
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            switch error as? SpeechAssetReader.Failure {
            case .range: ImportTrace.mark("whisper-track-range")
            case .noAudio: ImportTrace.mark("whisper-track-empty")
            case .reader: ImportTrace.mark("whisper-track-reader")
            case .format: ImportTrace.mark("whisper-track-format")
            case .incomplete: ImportTrace.mark("whisper-track-incomplete")
            case nil: ImportTrace.mark("whisper-track-system")
            }
            return nil
        }
    }

    private static func exportedAudio(_ file: URL, part: SpeechBatch.Part) throws -> AVAudioPCMBuffer {
        do {
            let audio = try SpeechPCM.whisperAudio(file, duration: part.duration)
            ImportTrace.mark("whisper-pcm-ready")
            return audio
        } catch {
            try Task.checkCancellation()
            switch error as? SpeechPCM.Failure {
            case .fileOpen: ImportTrace.mark("whisper-pcm-open")
            case .empty: ImportTrace.mark("whisper-pcm-empty")
            case .overrun: ImportTrace.mark("whisper-pcm-overrun")
            case .truncated: ImportTrace.mark("whisper-pcm-truncated")
            case .read: ImportTrace.mark("whisper-pcm-read")
            case .conversion: ImportTrace.mark("whisper-pcm-conversion")
            case .invalidFormat: ImportTrace.mark("whisper-pcm-format")
            case nil: ImportTrace.mark("whisper-pcm-system")
            }
            throw SpeechPartFailure("音频未能完整转换为 Whisper 需要的单声道格式。")
        }
    }

    private static func transcribePart(_ file: URL, asset: AVAsset, part: SpeechBatch.Part, range: CMTimeRange,
                                       locale: Locale, progress: Progress, backup: WhisperEngine?) async throws -> [NoteCue] {
        var primary: SpeechPartFailure?
        do {
            if let cues = try await ModernSpeech.transcribeIfInstalled(file, part: part, locale: locale,
                                                                       progress: progress),
               !cues.isEmpty || backup == nil {
                return cues
            }
        } catch {
            try Task.checkCancellation()
            primary = (error as? SpeechPartFailure) ?? SpeechPartFailure("系统无法读取本段音频。")
        }
        try Task.checkCancellation()
        if let backup {
            // Once the user has installed the optional model, an interrupted
            // system analysis can recover locally without dictation permission.
            do {
                let direct = try await originalAudio(asset, part: part)
                let buffer = try direct ?? exportedAudio(file, part: part)
                let result = try await backup.transcribe(buffer, part: part, locale: locale, progress: progress)
                if let primary, !primary.recovered.isEmpty, result.isEmpty { throw primary }
                return result
            } catch {
                try Task.checkCancellation()
                let failure = error as? SpeechPartFailure
                let original = primary?.recovered ?? []
                let recovered = failure?.recovered ?? []
                throw SpeechPartFailure(failure?.errorDescription ?? "Whisper 未完成识别，请重试当前片段。",
                                        recovered: SpeechBatch.bestPartial(original, recovered),
                                        stop: failure?.stop ?? false)
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        // Isolated tests must not prompt for new permissions.
        if ProcessInfo.processInfo.arguments.contains("-itb-speech-fixture"),
           Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true {
            throw primary ?? SpeechPartFailure("英语语音包在转写前已不可用。", stop: true)
        }
        #endif
        // The fallback is also local. Never try a remote recognizer when a
        // speech pack is missing, an analyzer failed, or permissions changed.
        let recognizer: SFSpeechRecognizer
        do {
            guard let local = SFSpeechRecognizer(locale: locale), SpeechInput.accepts(local.locale, for: locale),
                  local.supportsOnDeviceRecognition else {
                throw MediaFailure("所选语言没有可用的离线听写。可检查系统听写设置或导入字幕。")
            }
            try await authorize()
            try Task.checkCancellation()
            try checkAvailability(local)
            recognizer = local
        } catch {
            try Task.checkCancellation()
            let message = (primary?.errorDescription ?? "") + error.localizedDescription
            throw SpeechPartFailure(message, recovered: primary?.recovered ?? [], stop: primary == nil)
        }
        let result: [NoteCue]
        do {
            result = try await recognize(file, using: recognizer, range: range)
        } catch {
            try Task.checkCancellation()
            throw SpeechPartFailure((primary?.errorDescription ?? "") + error.localizedDescription,
                                    recovered: primary?.recovered ?? [])
        }
        if let primary, !primary.recovered.isEmpty, result.isEmpty { throw primary }
        return result
    }

    private static func audioInterval(_ asset: AVURLAsset) async throws -> CMTimeRange {
        do {
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let track = tracks.first else { throw MediaFailure("这个文件没有音轨，请改用字幕。") }
            let duration = try await asset.load(.duration)
            guard duration.seconds.isFinite, duration.seconds > 0 else {
                throw MediaFailure("无法读取媒体时长。")
            }
            guard duration.seconds <= 30 * 60 else {
                throw MediaFailure("本机转写支持 30 分钟以内的音视频，请先裁剪或导入字幕。")
            }
            let full = CMTimeRange(start: .zero, duration: duration)
            guard tracks.count == 1 else { return full }
            // A video's audio may start late or end before the last frame.
            let audio = try await track.load(.timeRange)
            let range = CMTimeRangeGetIntersection(full, otherRange: audio)
            guard range.duration.seconds.isFinite, range.duration.seconds > 0 else {
                throw MediaFailure("音轨没有可读的内容。")
            }
            return range
        } catch let failure as MediaFailure {
            throw failure
        } catch {
            try Task.checkCancellation()
            throw MediaFailure("无法读取音频，请选择本机完整且未受保护的音视频文件。")
        }
    }

    @MainActor
    private static func authorize() async throws {
        guard PermissionPurpose.has("NSSpeechRecognitionUsageDescription") else {
            throw MediaFailure("当前应用或容器缺少语音识别权限说明，请改用字幕。")
        }
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            let responses = AsyncStream<SFSpeechRecognizerAuthorizationStatus> { stream in
                SFSpeechRecognizer.requestAuthorization { result in
                    stream.yield(result)
                    stream.finish()
                }
            }
            var iterator = responses.makeAsyncIterator()
            guard let result = await iterator.next() else { throw CancellationError() }
            status = result
        }
        guard status == .authorized else {
            throw MediaFailure("未获语音识别权限，请在“设置 → 隐私与安全性 → 语音识别”中允许应用或容器访问，或导入字幕。")
        }
    }

    private static func checkAvailability(_ recognizer: SFSpeechRecognizer) throws {
        // requiresOnDeviceRecognition is honored only if this capability is true.
        guard recognizer.supportsOnDeviceRecognition else {
            throw MediaFailure("所选语言的本机识别不可用，请检查系统听写语言包或导入字幕。")
        }
        guard recognizer.isAvailable else {
            throw MediaFailure("系统语音识别暂不可用，请稍后重试或导入字幕。")
        }
    }

    private static func recognize(_ file: URL, using recognizer: SFSpeechRecognizer,
                                  range: CMTimeRange) async throws -> [NoteCue] {
        try Task.checkCancellation()
        try checkAvailability(recognizer)
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        // The stream ends on Swift task cancellation even when Speech never calls back.
        let (results, sink) = AsyncThrowingStream<[NoteCue], Error>.makeStream()
        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result, result.isFinal {
                let transcription = result.bestTranscription
                let segments = transcription.segments.map {
                    SpeechInput.Segment(timestamp: $0.timestamp, duration: $0.duration, substringRange: $0.substringRange)
                }
                do {
                    let cues = try SpeechInput.cues(transcription.formattedString, segments: segments,
                                                    duration: range.duration.seconds, audioOffset: range.start.seconds)
                    sink.yield(cues)
                    sink.finish()
                } catch {
                    sink.finish(throwing: error)
                }
            } else if let error = error as NSError? {
                switch (error.domain, error.code) {
                case ("kAFAssistantErrorDomain", 1110):
                    sink.yield([]) // Silent clip. Continue with the next one.
                    sink.finish()
                case ("kLSRErrorDomain", 102):
                    sink.finish(throwing: MediaFailure("备用离线听写缺少该语言资源，可安装 Whisper 或改用字幕。"))
                case ("kLSRErrorDomain", 201):
                    sink.finish(throwing: MediaFailure("系统听写已关闭，请在“设置 → 通用 → 键盘”中启用听写。"))
                case ("kAFAssistantErrorDomain", 1700):
                    sink.finish(throwing: MediaFailure("应用或容器未获语音识别权限，请改用字幕。"))
                default:
                    sink.finish(throwing: MediaFailure("离线听写中断（代码 \(error.code)），请保持应用在前台重试，或导入字幕。"))
                }
            }
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(90))
            sink.finish(throwing: MediaFailure("本机识别超时，请稍后重试或导入字幕。"))
        }
        defer {
            timeout.cancel()
            if task.state != .completed { task.cancel() }
        }
        var iterator = results.makeAsyncIterator()
        guard let result = try await iterator.next() else { throw CancellationError() }
        return result
    }
}
