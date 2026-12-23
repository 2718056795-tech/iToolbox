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
        let audio = try await asset.loadTracks(withMediaType: .audio)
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
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            session.fileLengthLimit = limit
            do {
                try await export(session, to: url, type: .mp4)
                let result = AVURLAsset(url: url)
                let actualDuration = try await result.load(.duration).seconds
                let outputVideo = try await videoRange(result).duration.seconds
                if !audio.isEmpty, try await result.loadTracks(withMediaType: .audio).isEmpty {
                    throw MediaFailure("压缩后缺少原视频的音轨。")
                }
                guard outputVideo >= videoDuration - min(0.15, videoDuration * 0.01), actualDuration.isFinite,
                      actualDuration >= duration - min(0.15, duration * 0.01) else {
                    throw MediaFailure("压缩结果不完整。")
                }
                let output = try MediaFile(url)
                if output.bytes <= limit { return }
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

    static func audio(_ source: URL, to url: URL) async throws {
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw MediaFailure("所选视频没有音轨。") }
        try await audio(asset, to: url)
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

    static func gif(_ source: URL, to url: URL, progress: Progress? = nil) async throws {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: source)
        // A movie may have leading silence or an audio tail with no corresponding video frames.
        let range = try await videoRange(asset)
        let duration = range.duration.seconds
        // GIF encodes each frame's duration as an unsigned 16-bit number of hundredths.
        guard duration <= 80 * 655.35 else { throw MediaFailure("时长超出 GIF 的帧间隔范围。") }
        let count = Int(max(duration < 0.04 ? 1 : 2, min(80, (duration * 10).rounded())))
        progress?.totalUnitCount = Int64(count + 1)
        // Even if ImageIO retains every frame, bound their total area to 16 megapixels.
        let edge = min(720, floor(sqrt(16_000_000 / Double(count))))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: edge, height: edge)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw MediaFailure("无法创建 GIF。")
        }
        let loop: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        CGImageDestinationSetProperties(gif, loop as CFDictionary)
        // Sample the entire clip. Round cumulative timestamps to avoid timing drift.
        var previousTick = 0
        for index in 0..<count {
            try Task.checkCancellation()
            let offset = CMTime(seconds: duration * Double(index) / Double(count), preferredTimescale: 60_000)
            let time = CMTimeAdd(range.start, offset)
            let (image, _) = try await generator.image(at: time)
            try Task.checkCancellation()
            let tick = Int((duration * 100 * Double(index + 1) / Double(count)).rounded())
            let delay = Double(max(2, tick - previousTick)) / 100
            previousTick = tick
            autoreleasepool {
                let frame: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
                CGImageDestinationAddImage(gif, image, frame as CFDictionary)
            }
            progress?.completedUnitCount = Int64(index + 1)
        }
        try Task.checkCancellation()
        guard CGImageDestinationFinalize(gif) else { throw MediaFailure("GIF 写入失败，请检查可用空间。") }
        progress?.completedUnitCount = Int64(count + 1)
    }
}
