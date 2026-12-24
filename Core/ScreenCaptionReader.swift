#if canImport(AVFoundation) && canImport(Vision)
import AVFoundation
import Vision

enum ScreenCaptionReader {
    enum Area: String, CaseIterable, Sendable {
        case bottom = "下方", middle = "中部", full = "整个画面"

        var bounds: CGRect {
            switch self {
            case .bottom: return CGRect(x: 0, y: 0, width: 1, height: 0.4)
            case .middle: return CGRect(x: 0, y: 0.3, width: 1, height: 0.4)
            case .full: return CGRect(x: 0, y: 0, width: 1, height: 1)
            }
        }
    }

    struct Reading: Sendable {
        let cues: [NoteCue]
        let interruption: String?
    }

    private typealias Failure = ScreenCaptions.Failure

    static func read(_ source: URL, area: Area, progress: Progress) async throws -> Reading {
        try Task.checkCancellation()
        guard source.isFileURL, (source.host ?? "").isEmpty || source.host == "localhost",
              !["m3u", "m3u8"].contains(source.pathExtension.lowercased()),
              let file = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              file.isRegularFile == true, file.isSymbolicLink != true, (file.fileSize ?? 0) > 0 else {
            throw Failure("请选择已完整下载到本机的视频文件。")
        }
        let asset = AVURLAsset(url: source, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue),
            AVURLAssetPreferPreciseDurationAndTimingKey: true
        ])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw Failure("此文件没有视频画面，请选择可播放的视频。")
        }
        let range = try await track.load(.timeRange)
        let duration = try await asset.load(.duration)
        let end = CMTimeRangeGetEnd(range)
        guard range.start.isNumeric, end.isNumeric, duration.isNumeric else {
            throw Failure("无法读取视频时长。")
        }
        let windows = try ScreenCaptions.windows(start: max(0, range.start.seconds),
                                                end: min(duration.seconds, end.seconds))
        let frames = AVAssetImageGenerator(asset: asset)
        frames.appliesPreferredTrackTransform = true
        frames.maximumSize = CGSize(width: 1440, height: 1440)
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero

        let request = VNRecognizeTextRequest()
        request.regionOfInterest = area.bounds
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        let languages = try request.supportedRecognitionLanguages()
        let preferred = ["zh-Hans", "en-US", "zh-Hant", "ja-JP"].filter(languages.contains)
        if !preferred.isEmpty { request.recognitionLanguages = preferred }

        progress.totalUnitCount = Int64(windows.count)
        var timeline = ScreenCaptions()
        for (index, window) in windows.enumerated() {
            do {
                try Task.checkCancellation()
                if progress.isCancelled { throw CancellationError() }
                let time = CMTime(seconds: window.midpoint, preferredTimescale: 60_000)
                let (image, _) = try await frames.image(at: time)
                try Task.checkCancellation()
                try autoreleasepool {
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                    try Task.checkCancellation()
                    if progress.isCancelled { throw CancellationError() }
                    var score: Float = 0
                    let lines = (request.results ?? []).compactMap { line -> ScreenCaptions.Line? in
                        guard let word = line.topCandidates(1).first, word.confidence >= 0.3 else { return nil }
                        score += word.confidence
                        return ScreenCaptions.Line(text: word.string, box: line.boundingBox)
                    }
                    let confidence = score / Float(max(1, lines.count))
                    try timeline.append(ScreenCaptions.arrange(lines), confidence: confidence, window: window)
                }
                progress.completedUnitCount = Int64(index + 1)
            } catch {
                let cancelled = Task.isCancelled || progress.isCancelled
                let reason = cancelled ? "已取消识别。" : error.localizedDescription
                guard !timeline.cues.isEmpty else {
                    if cancelled { throw CancellationError() }
                    throw Failure("无法识别视频画面。\(reason)")
                }
                let time = String(format: "%.1f", window.start)
                return Reading(cues: timeline.cues, interruption: "仅处理到第 \(time) 秒。\(reason)")
            }
        }
        guard !timeline.cues.isEmpty else {
            throw Failure("此区域未发现清晰字幕。可选择整个画面，或在「音视频」中转写人声。")
        }
        return Reading(cues: timeline.cues, interruption: nil)
    }
}
#endif
