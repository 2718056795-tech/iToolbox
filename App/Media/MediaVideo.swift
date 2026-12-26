import AVFoundation
import ImageIO
import UniformTypeIdentifiers

// The only cross-task operation on an iOS 17 export is AVFoundation’s
// cancellation request. Configuration remains local to the exporting task.
private struct LegacyExportCancellation: @unchecked Sendable {
    private let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) { self.session = session }
    func request() { session.cancelExport() }
}

enum MediaVideo {
    private static func videoRange(_ asset: AVAsset) async throws -> CMTimeRange {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaFailure("此文件没有视频画面。")
        }
        let range = try await track.load(.timeRange)
        guard range.start.isNumeric, range.duration.isNumeric, range.duration.seconds > 0 else {
            throw MediaFailure("无法读取视频时长。")
        }
        return range
    }

    static func validateMovie(_ source: URL) async throws {
        let asset = AVURLAsset(url: source)
        let range = try await videoRange(asset)
        let reader = AVAssetImageGenerator(asset: asset)
        reader.maximumSize = CGSize(width: 64, height: 64)
        _ = try await reader.image(at: range.start)
    }

    static func compress(_ source: URL, to url: URL, limit: Int64) async throws {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        let videoDuration = try await videoRange(asset).duration.seconds
        let audioDurations = try await trackDurations(asset, type: .audio)
        guard duration.isFinite, duration > 0 else {
            throw MediaFailure("无法读取视频时长或画面。")
        }

        // AVFoundation treats fileLengthLimit as a request; validate both size and duration.
        let presets = [AVAssetExportPreset1920x1080, AVAssetExportPreset1280x720,
                       AVAssetExportPreset960x540, AVAssetExportPreset640x480, AVAssetExportPresetLowQuality]
        var lastError: Error?
        var smallest: Int64?
        for preset in presets {
            try Task.checkCancellation()
            guard let session = AVAssetExportSession(asset: asset, presetName: preset),
                  session.supportedFileTypes.contains(.mp4) else { continue }
            // Inspect each preset under its own URL. Never publish a partial
            // export or reuse an AVAsset for an earlier, larger candidate.
            let trial = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
            defer { try? FileManager.default.removeItem(at: trial) }
            session.fileLengthLimit = limit
            do {
                try await export(session, to: trial, type: .mp4)
                let result = AVURLAsset(url: trial)
                let actualDuration = try await result.load(.duration).seconds
                let outputVideo = try await videoRange(result).duration.seconds
                let outputAudio = try await trackDurations(result, type: .audio)
                guard outputAudio.count == audioDurations.count,
                      zip(outputAudio, audioDurations).allSatisfy({ actual, original in
                          actual >= original - min(0.15, original * 0.01)
                      }) else {
                    throw MediaFailure("压缩结果未完整保留原视频的音轨。")
                }
                guard outputVideo >= videoDuration - min(0.15, videoDuration * 0.01), actualDuration.isFinite,
                      actualDuration >= duration - min(0.15, duration * 0.01) else {
                    throw MediaFailure("压缩结果不完整。")
                }
                let output = try MediaFile(trial)
                if output.bytes <= limit {
                    try Task.checkCancellation()
                    try FileManager.default.moveItem(at: trial, to: url)
                    return
                }
                smallest = min(smallest ?? output.bytes, output.bytes)
            } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }
        if let smallest {
            let size = ByteCountFormatter.string(fromByteCount: smallest, countStyle: .decimal)
            throw MediaFailure("最小完整视频为 \(size)，仍超过上限。请增大目标大小。")
        }
        let detail = lastError?.localizedDescription ?? "此编码不支持 MP4 导出。"
        throw MediaFailure("未能在目标大小内导出完整视频。\(detail) 请尝试增大目标或更换原件。")
    }

    private static func trackDurations(_ asset: AVAsset, type: AVMediaType) async throws -> [Double] {
        var durations: [Double] = []
        for track in try await asset.loadTracks(withMediaType: type) {
            let duration = try await track.load(.timeRange).duration.seconds
            guard duration.isFinite, duration >= 0 else { throw MediaFailure("无法读取音轨时长。") }
            durations.append(duration)
        }
        return durations.sorted()
    }

    static func audio(_ source: URL, to url: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard try await hasAudio(asset) else { throw MediaFailure("所选视频没有音轨。") }
        try await audio(asset, to: url)
    }

    static func hasAudio(_ source: URL) async throws -> Bool {
        try await hasAudio(AVURLAsset(url: source))
    }

    private static func hasAudio(_ asset: AVAsset) async throws -> Bool {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        return !tracks.isEmpty
    }

    static func audio(_ asset: AVAsset, to url: URL, range: CMTimeRange? = nil) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw MediaFailure("此音轨不支持 M4A 导出。")
        }
        if let range { session.timeRange = range }
        try await export(session, to: url, type: .m4a)
    }

    private static func export(_ session: AVAssetExportSession, to url: URL, type: AVFileType) async throws {
        if #available(iOS 18.0, *) {
            try await session.export(to: url, as: type)
        } else {
            session.outputURL = url
            session.outputFileType = type
            let cancellation = LegacyExportCancellation(session)
            await withTaskCancellationHandler {
                await session.export()
            } onCancel: {
                cancellation.request()
            }
            try Task.checkCancellation()
            guard session.status == .completed else {
                throw session.error ?? MediaFailure("系统编码器无法完成转换。")
            }
        }
    }

    static func gifDuration(_ source: URL) async throws -> Double {
        let movie = try await gifMovie(source)
        return movie.range.duration.seconds
    }

    static func gifPreview(_ source: URL, at start: Double) async throws -> CGImage {
        let movie = try await gifMovie(source)
        let offset = try VideoGIF.previewTime(start, videoDuration: movie.range.duration.seconds)
        let generator = frameGenerator(movie.asset, maxEdge: 720)
        let image: CGImage
        do {
            image = try await frame(generator, from: movie.range.start, at: offset)
        } catch {
            try Task.checkCancellation()
            // At the rightmost slider position some codecs round the request
            // up to the exclusive end. Retry within the last quarter-second.
            guard start >= movie.range.duration.seconds else { throw error }
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 4)
            image = try await frame(generator, from: movie.range.start, at: offset)
        }
        try Task.checkCancellation()
        return image
    }

    // Live Photos and downloaded animations retain the complete video track.
    static func gif(_ source: URL, to url: URL, progress: Progress? = nil) async throws {
        try checkGIFCancellation(progress)
        let movie = try await gifMovie(source)
        let plan = try VideoGIF.fullLength(movie.range.duration.seconds)
        try await writeGIF(movie, plan: plan, to: url, progress: progress)
    }

    static func gif(_ source: URL, to url: URL, start: Double, duration: Double,
                    fps: Int, progress: Progress? = nil) async throws {
        try checkGIFCancellation(progress)
        let movie = try await gifMovie(source)
        let plan = try VideoGIF(videoDuration: movie.range.duration.seconds, start: start,
                                duration: duration, fps: fps)
        try await writeGIF(movie, plan: plan, to: url, progress: progress)
    }

    private struct GIFMovie {
        let asset: AVURLAsset
        let range: CMTimeRange
    }

    private static func gifMovie(_ source: URL) async throws -> GIFMovie {
        try Task.checkCancellation()
        guard source.isFileURL, (source.host ?? "").isEmpty || source.host == "localhost",
              !["m3u", "m3u8"].contains(source.pathExtension.lowercased()),
              let info = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) > 0 else {
            throw MediaFailure("请选择已完整下载到本机的视频文件。")
        }
        let asset = AVURLAsset(url: source, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue),
            AVURLAssetPreferPreciseDurationAndTimingKey: true
        ])
        do {
            // Audio can begin before the first frame, or outlast the video.
            let range = try await videoRange(asset)
            try Task.checkCancellation()
            guard range.start.seconds.isFinite, range.duration.seconds.isFinite,
                  CMTimeRangeGetEnd(range).isNumeric else { throw MediaFailure("无法读取视频时长。") }
            return GIFMovie(asset: asset, range: range)
        } catch {
            try Task.checkCancellation()
            throw (error as? MediaFailure) ?? MediaFailure("无法读取视频画面，请检查文件是否完整、未受保护。")
        }
    }

    private static func frameGenerator(_ asset: AVAsset, maxEdge: Int) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        // Some video decoders align output to an even pixel boundary.
        let edge = maxEdge - maxEdge % 2
        generator.maximumSize = CGSize(width: edge, height: edge)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    private static func frame(_ generator: AVAssetImageGenerator, from first: CMTime,
                              at offset: Double) async throws -> CGImage {
        try Task.checkCancellation()
        let sample = CMTimeAdd(first, CMTime(seconds: offset, preferredTimescale: VideoGIF.timescale))
        guard sample.isNumeric else { throw MediaFailure("无法读取所选画面时间。") }
        do {
            let (image, _) = try await generator.image(at: sample)
            return image
        } catch {
            try Task.checkCancellation()
            throw MediaFailure("无法读取所选画面，请换一个片段或检查视频是否已损坏。")
        }
    }

    private static func checkGIFCancellation(_ progress: Progress?) throws {
        try Task.checkCancellation()
        if progress?.isCancelled == true { throw CancellationError() }
    }

    private static func writeGIF(_ movie: GIFMovie, plan: VideoGIF, to url: URL,
                                 progress: Progress?) async throws {
        try checkGIFCancellation(progress)
        let files = FileManager.default
        guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost",
              !url.hasDirectoryPath, !files.fileExists(atPath: url.path) else {
            throw MediaFailure("GIF 输出路径无效或文件已存在。")
        }
        let folder = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let staged = folder.appendingPathComponent("animation.gif")
        progress?.completedUnitCount = 0
        progress?.totalUnitCount = Int64(plan.frameCount + 1)
        try await encodeGIF(movie, plan: plan, to: staged, progress: progress)
        try checkGIFCancellation(progress)
        try verifyGIF(staged, plan: plan, progress: progress)
        try checkGIFCancellation(progress)
        try files.moveItem(at: staged, to: url)
        progress?.completedUnitCount = Int64(plan.frameCount + 1)
    }

    private static func encodeGIF(_ movie: GIFMovie, plan: VideoGIF, to url: URL,
                                  progress: Progress?) async throws {
        let generator = frameGenerator(movie.asset, maxEdge: plan.maxEdge)
        guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString,
                                                        plan.frameCount, nil) else {
            throw MediaFailure("无法创建 GIF。")
        }
        let loop: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        CGImageDestinationSetProperties(gif, loop as CFDictionary)
        for (index, timing) in plan.frames.enumerated() {
            try checkGIFCancellation(progress)
            let image = try await frame(generator, from: movie.range.start, at: timing.time)
            try checkGIFCancellation(progress)
            guard image.width > 0, image.height > 0, max(image.width, image.height) <= plan.maxEdge else {
                throw MediaFailure("视频画面尺寸异常，无法生成 GIF。")
            }
            autoreleasepool {
                let properties: [CFString: Any] = [
                    // The clamped property alone can impose a 100 ms delay.
                    // Preserve 6/7-centisecond frame times at 15 fps.
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFUnclampedDelayTime: timing.delay,
                        kCGImagePropertyGIFDelayTime: timing.delay
                    ]
                ]
                CGImageDestinationAddImage(gif, image, properties as CFDictionary)
            }
            progress?.completedUnitCount = Int64(index + 1)
        }
        try checkGIFCancellation(progress)
        guard CGImageDestinationFinalize(gif) else { throw MediaFailure("GIF 写入失败，请检查可用空间。") }
    }

    private static func verifyGIF(_ url: URL, plan: VideoGIF, progress: Progress?) throws {
        let failure = MediaFailure("GIF 文件不完整或播放时间异常，请缩短片段再试。")
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let decode = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let type = CGImageSourceGetType(source), type as String == UTType.gif.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) == plan.frameCount else { throw failure }
        if plan.frameCount > 1 {
            guard let info = CGImageSourceCopyProperties(source, nil) as? [String: Any],
                  let gif = info[kCGImagePropertyGIFDictionary as String] as? [String: Any],
                  (gif[kCGImagePropertyGIFLoopCount as String] as? NSNumber)?.intValue == 0 else { throw failure }
        }
        for (index, timing) in plan.frames.enumerated() {
            try checkGIFCancellation(progress)
            try autoreleasepool {
                let boundary = index == 0 || index == plan.frameCount - 1
                guard let image = CGImageSourceCreateImageAtIndex(source, index, boundary ? decode : options),
                      image.width > 0, image.height > 0, max(image.width, image.height) <= plan.maxEdge,
                      CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else { throw failure }
                if plan.frameCount > 1 {
                    guard let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
                          let gif = info[kCGImagePropertyGIFDictionary as String] as? [String: Any],
                          let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime as String]
                                       ?? gif[kCGImagePropertyGIFDelayTime as String]) as? NSNumber,
                          abs(delay.doubleValue - timing.delay) < 0.005 else { throw failure }
                }
            }
        }
    }
}
