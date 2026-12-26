import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

enum HLSDownloadError: LocalizedError {
    case playlist, invalidSegment(Int), largeSegment, noVideo, shortMovie
    var errorDescription: String? {
        switch self {
        case .playlist: return "未取得有效的 M3U8 播放列表，请重新复制完整链接。"
        case .invalidSegment(let n): return "第 \(n) 个视频分片格式异常或不完整，未保存残缺视频。"
        case .largeSegment: return "单个视频分片超过 32 MB，请换用较低画质的播放列表。"
        case .noVideo: return "未找到完整的视频轨道。请检查是否选中了音频清单或缺失的视频分片。"
        case .shortMovie: return "视频时长不足，未保存残缺内容。请重新获取播放链接。"
        }
    }
}

enum HLSDownloader {
    static func isPlaylist(_ data: Data) -> Bool {
        String(decoding: data.prefix(32), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
            .hasPrefix("#EXTM3U")
    }

    static func save(_ item: MediaLink, to directory: URL, index: Int, progress: Progress?,
                     fetch: MediaResolver.Fetch?) async throws -> URL {
        var next = item.url
        var visited = Set<URL>()
        for _ in 0..<4 {
            guard visited.insert(next).inserted else { throw LinkError.redirect }
            let (result, page) = try await MediaResolver.follow(next, referer: item.referer, fetch: fetch ?? MediaTransfer.get)
            guard case .page(let data) = result, isPlaylist(data) else { throw HLSDownloadError.playlist }
            switch try HLSPlaylist.parse(data, pageURL: page) {
            case .master(let variant):
                next = variant
            case .media(let initialization, let segments, let duration):
                let load: MediaResolver.Fetch = fetch ?? { url, referer, _ in
                    try await MediaTransfer.get(url, referer: referer, destination: nil, progress: nil, purpose: .segment)
                }
                return try await assemble(initialization: initialization, segments: segments, duration: duration, page: page,
                                          directory: directory, index: index, progress: progress, fetch: load)
            }
        }
        throw LinkError.redirect
    }

    private static func assemble(initialization: URL?, segments: [URL], duration: Double, page: URL, directory: URL,
                                 index: Int, progress: Progress?, fetch: MediaResolver.Fetch) async throws -> URL {
        let fragmented = initialization != nil
        let files = FileManager.default
        let ext = fragmented ? "mp4" : "ts"
        let temporary = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        let target = directory.appendingPathComponent(String(format: "iToolbox-%03d", index))
        let mp4 = target.appendingPathExtension("mp4")
        guard files.createFile(atPath: temporary.path, contents: nil) else { throw LinkError.storage }
        defer { try? files.removeItem(at: temporary) }
        let paths = (initialization.map { [$0] } ?? []) + segments
        progress?.totalUnitCount = Int64(paths.count)
        var total = 0
        var fragment: HLSFragment?
        var videoSeconds = 0.0
        let output = try FileHandle(forWritingTo: temporary)
        do {
            // Keep memory bounded to one segment. Check the entire playlist before requesting any media.
            for (position, path) in paths.enumerated() {
                try Task.checkCancellation()
                let (response, _) = try await MediaResolver.follow(path, referer: ShareURL.origin(page), fetch: fetch)
                guard case .page(let bytes) = response, !bytes.isEmpty else {
                    throw HLSDownloadError.invalidSegment(position + 1)
                }
                guard bytes.count <= 32_000_000 else { throw HLSDownloadError.largeSegment }
                total += bytes.count
                guard total <= 512_000_000 else { throw LinkError.tooLarge }
                if fragmented {
                    if position == 0 {
                        fragment = HLSFragment(bytes)
                        try Task.checkCancellation()
                        guard fragment != nil else { throw HLSDownloadError.noVideo }
                    } else {
                        let seconds = fragment?.videoDuration(in: bytes)
                        try Task.checkCancellation()
                        guard let seconds else { throw HLSDownloadError.invalidSegment(position) }
                        videoSeconds += seconds
                    }
                } else if bytes.count % 188 != 0 || bytes.first != 0x47 {
                    // Program tables and video packets can span short segments.
                    // Every packet is inspected once on the completed stream.
                    throw HLSDownloadError.invalidSegment(position + 1)
                }
                try output.write(contentsOf: bytes)
                progress?.completedUnitCount = Int64(position + 1)
            }
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        try Task.checkCancellation()
        if fragmented {
            guard coversPlaylist(videoSeconds, expected: duration) else { throw HLSDownloadError.shortMovie }
            #if canImport(AVFoundation)
            let asset = AVURLAsset(url: temporary, options: [
                AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
            ])
            let tracks = try? await asset.loadTracks(withMediaType: .video)
            try Task.checkCancellation()
            guard tracks?.isEmpty == false else { throw HLSDownloadError.noVideo }
            #endif
        } else {
            guard try TransportStream.hasVideo(at: temporary, minimumDuration: minimumDuration(duration)) else {
                throw HLSDownloadError.noVideo
            }
            #if canImport(AVFoundation)
            // Some systems only support TS as a file. When a video track is
            // readable, reject a cut-off tail even on a complete TS packet.
            let asset = AVURLAsset(url: temporary)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let timeline = try? await track.load(.timeRange), timeline.duration.seconds.isFinite,
               timeline.duration.seconds > 0, !coversPlaylist(timeline.duration.seconds, expected: duration) {
                throw HLSDownloadError.shortMovie
            }
            #endif
            if try await TransportStream.export(temporary, to: mp4) { return mp4 }
        }
        try Task.checkCancellation()
        let file = target.appendingPathExtension(ext)
        try files.moveItem(at: temporary, to: file)
        return file
    }

    /// Allow timescale rounding and short audio tails. Every part is required separately.
    static func coversPlaylist(_ video: Double, expected: Double) -> Bool {
        video.isFinite && video > 0 && video >= minimumDuration(expected)
    }

    private static func minimumDuration(_ expected: Double) -> Double {
        let tolerance = min(1.5, max(0.15, expected * 0.005), expected * 0.15)
        return expected - tolerance
    }
}
