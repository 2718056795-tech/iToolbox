import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

enum HLSDownloadError: LocalizedError {
    case playlist, invalidSegment(Int), largeSegment, unsupported
    var errorDescription: String? {
        switch self {
        case .playlist: return "未取得有效的 M3U8 播放列表，请重新复制完整链接。"
        case .invalidSegment(let n): return "第 \(n) 个视频分片格式异常或不完整，未保存残缺视频。"
        case .largeSegment: return "单个视频分片超过 32 MB，请换用较低画质的播放列表。"
        case .unsupported: return "仅支持未加密的 TS 点播和带独立初始化片段的 fMP4 点播。"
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
            case .media(let initialization, let segments):
                let load: MediaResolver.Fetch = fetch ?? { url, referer, _ in
                    try await MediaTransfer.get(url, referer: referer, destination: nil, progress: nil, purpose: .segment)
                }
                return try await assemble(initialization: initialization, segments: segments, page: page,
                                          directory: directory, index: index, progress: progress, fetch: load)
            }
        }
        throw LinkError.redirect
    }

    private static func assemble(initialization: URL?, segments: [URL], page: URL, directory: URL,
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
                    guard validFragment(bytes, initialization: position == 0) else {
                        throw HLSDownloadError.invalidSegment(position + 1)
                    }
                } else if bytes.count % 188 != 0 || !TransportStream.valid(bytes) {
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
            #if canImport(AVFoundation)
            let asset = AVURLAsset(url: temporary)
            guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else {
                throw HLSDownloadError.unsupported
            }
            #endif
        } else if try await TransportStream.export(temporary, to: mp4) {
            return mp4
        }
        try Task.checkCancellation()
        let file = target.appendingPathExtension(ext)
        try files.moveItem(at: temporary, to: file)
        return file
    }

    /// Require complete ISO BMFF boxes, including initialization metadata or a media fragment.
    static func validFragment(_ data: Data, initialization: Bool) -> Bool {
        if initialization {
            // Do not assemble protected sample entries or protection headers nested in moov.
            for marker in ["pssh", "sinf", "tenc", "encv", "enca"] where data.range(of: Data(marker.utf8)) != nil {
                return false
            }
        }
        var offset = data.startIndex
        var found = Set<String>()
        var count = 0
        while offset < data.endIndex {
            let remaining = data.endIndex - offset
            count += 1
            guard remaining >= 8, count <= 8192 else { return false }
            let tag = String(decoding: data[offset + 4 ..< offset + 8], as: UTF8.self)
            guard tag != "pssh" else { return false }
            found.insert(tag)
            var size = data[offset ..< offset + 4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            if size == 1 {
                guard remaining >= 16 else { return false }
                size = data[offset + 8 ..< offset + 16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                guard size >= 16 else { return false }
            }
            if size == 0 { size = UInt64(remaining) }
            guard size >= 8, size <= remaining else { return false }
            offset += Int(size)
        }
        return initialization ? found.isSuperset(of: ["ftyp", "moov"]) : found.isSuperset(of: ["moof", "mdat"])
    }
}
