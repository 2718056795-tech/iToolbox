import AVFoundation
import Speech

enum LocalTranscription {
    static func transcribe(_ url: URL, locale: Locale, progress: Progress) async throws -> [NoteCue] {
        try Task.checkCancellation()
        guard url.isFileURL, !["m3u", "m3u8"].contains(url.pathExtension.lowercased()) else {
            throw MediaFailure("请选择已下载到本机的音频或视频文件。")
        }
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
        let interval = try await audioInterval(asset)
        try Task.checkCancellation()
        if let cues = try await ModernSpeech.transcribeIfInstalled(asset, interval: interval,
                                                                   locale: locale, progress: progress) {
            return cues
        }
        // Authorization applies only to the legacy SFSpeechRecognizer path.
        try Task.checkCancellation()
        try await authorize()
        try Task.checkCancellation()
        guard let recognizer = SFSpeechRecognizer(locale: locale), accepts(recognizer.locale, for: locale) else {
            throw MediaFailure("系统不支持所选语音语言，请换一种语言或导入字幕。")
        }
        try checkAvailability(recognizer)

        // Balance chunks to stay below Speech's one-minute limit without a tiny final clip.
        let count = Int(ceil(interval.duration.seconds / 45))
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        var cues = [NoteCue]()
        progress.totalUnitCount = Int64(count * 2)
        progress.completedUnitCount = 0
        for index in 0..<count {
            try Task.checkCancellation()
            let file = folder.url.appendingPathComponent("\(index).m4a")
            defer { try? FileManager.default.removeItem(at: file) }
            let start = CMTimeMultiplyByRatio(interval.duration, multiplier: Int32(index), divisor: Int32(count))
            let end = CMTimeMultiplyByRatio(interval.duration, multiplier: Int32(index + 1), divisor: Int32(count))
            let range = CMTimeRange(start: interval.start + start, duration: end - start)
            do {
                try await MediaVideo.audio(asset, to: file, range: range)
            } catch {
                try Task.checkCancellation()
                throw MediaFailure("无法提取第 \(index + 1) 段音频，请检查文件格式和剩余空间。")
            }
            try Task.checkCancellation()
            progress.completedUnitCount += 1
            let part = try await recognize(file, using: recognizer, range: range)
            try Task.checkCancellation()
            cues.append(contentsOf: part)
            progress.completedUnitCount += 1
        }
        guard !cues.isEmpty else {
            throw MediaFailure("没有识别出人声，请检查所选语言和音轨，或改用字幕。")
        }
        return cues
    }

    static func accepts(_ actual: Locale, for requested: Locale) -> Bool {
        let language = actual.language.languageCode?.identifier
        guard let expected = requested.language.languageCode?.identifier else { return false }
        if expected == "zh" {
            let cantonese = language == "yue" || (language == "zh" && actual.region?.identifier == "HK")
            if requested.region?.identifier == "HK" { return cantonese }
            if cantonese { return false }
        }
        return language == expected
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
        // Container builds may expose both the guest and host app bundles.
        let apps = [Bundle.main] + Bundle.allBundles.filter { $0.bundleURL.pathExtension == "app" }
        guard apps.allSatisfy({ bundle in
            let purpose = bundle.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String
            return purpose?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }) else {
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
                sink.yield(cues(from: result.bestTranscription, in: range))
                sink.finish()
            } else if let error = error as NSError? {
                switch (error.domain, error.code) {
                case ("kAFAssistantErrorDomain", 1110):
                    sink.yield([]) // Silent clip. Continue with the next one.
                    sink.finish()
                case ("kLSRErrorDomain", 102):
                    sink.finish(throwing: MediaFailure("本机缺少所选语言的语音包，请先在系统中安装或改用字幕。"))
                case ("kLSRErrorDomain", 201):
                    sink.finish(throwing: MediaFailure("系统听写已关闭，请在“设置 → 通用 → 键盘”中启用听写。"))
                case ("kAFAssistantErrorDomain", 1700):
                    sink.finish(throwing: MediaFailure("应用或容器未获语音识别权限，请改用字幕。"))
                default:
                    sink.finish(throwing: MediaFailure("本机识别中断，请保持应用在前台重试，或导入字幕。"))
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

    private static func cues(from transcription: SFTranscription, in range: CMTimeRange) -> [NoteCue] {
        let text = transcription.formattedString as NSString
        let duration = range.duration.seconds
        let segments = transcription.segments.filter {
            $0.timestamp.isFinite && $0.timestamp >= 0 && $0.timestamp < duration &&
            $0.substringRange.location >= 0 && $0.substringRange.location < text.length
        }
        // Slice the formatted text at UTF-16 segment offsets to preserve punctuation
        // and word spacing for both Chinese and Latin-script languages.
        var output = [NoteCue]()
        var start = segments.first?.timestamp ?? 0
        var previousEnd = start
        var offset = 0
        func emit(until end: Int) {
            let part = text.substring(with: NSRange(location: offset, length: end - offset))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty { output.append(NoteCue(start: range.start.seconds + start, text: part)) }
        }
        for segment in segments {
            let next = segment.substringRange.location
            if next > offset, segment.timestamp - start >= 7 || segment.timestamp - previousEnd >= 1.2 {
                emit(until: next)
                offset = next
                start = segment.timestamp
            }
            previousEnd = segment.timestamp + segment.duration
        }
        emit(until: text.length)
        return output
    }
}
