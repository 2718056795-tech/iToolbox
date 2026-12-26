import Foundation
#if canImport(AVFoundation)
import AVFoundation
import ImageIO
#endif

enum MediaResolver {
    typealias Fetch = (URL, URL?, URL?) async throws -> MediaResponse

    static func resolve(_ text: String, fetch: Fetch = MediaTransfer.get) async throws -> [MediaLink] {
        let initial = try ShareURL.extract(text)
        // A pasted preview identifies the source without probing a single CDN. Keep the
        // lightweight preview for the grid and all source hosts for download retries.
        if ChineseMediaParser.isRedPreview(initial) || TweetMedia.isThumbnail(initial) {
            let candidates = ChineseMediaParser.originalLinks(for: initial, kind: .image)
            guard let item = source(candidates, kind: .image, referer: nil, preview: initial) else {
                throw LinkError.watermarked
            }
            return [item]
        }
        let (response, url) = try await follow(initial, fetch: fetch)
        try Task.checkCancellation()
        switch response {
        case .media(let format):
            let candidates = ChineseMediaParser.originalLinks(for: url, kind: format.kind)
            guard let original = source(candidates, kind: format.kind, referer: nil, format: format) else {
                throw LinkError.watermarked
            }
            return [original]
        case .redirect: throw LinkError.redirect
        case .page(let data):
            if HLSDownloader.isPlaylist(data) {
                return [MediaLink(url: url, kind: .hls, referer: nil)]
            }
            var links: [MediaLink]
            let name: String
            if let posts = try PublicPostExtractor.parse(data, responseURL: url) {
                name = ShareURL.matches(url, "bsky.app") ? "Bluesky" : "Streamable"
                links = posts
            } else if let pin = try PinterestExtractor.parse(data, responseURL: url) {
                name = "Pinterest"
                links = pin
            } else if let post = try await ParseVideoExtractor.parse(data, responseURL: url, fetch: fetch) {
                name = post.name
                links = post.links
            } else if url.host?.lowercased() == "api.fxtwitter.com" {
                name = "X"
                do { links = try TweetMedia.parse(data) }
                catch let error as LinkError { throw error }
                catch { throw LinkError.noMedia(name) }
            } else {
                let html = String(decoding: data, as: UTF8.self)
                if ShareURL.isRed(url) || ShareURL.isDouyin(url) {
                    name = ShareURL.isRed(url) ? "小红书" : "抖音"
                    links = ChineseMediaParser.parse(html, pageURL: url)
                    if links.isEmpty {
                        // Unavailable posts often have an og:image containing a generic logo or cover.
                        links = WebMediaParser.parse(html, pageURL: url).filter { $0.kind != .image }
                    }
                } else {
                    // Unmatched landing pages and access gates can advertise an app icon or avatar
                    // instead of the posted media. Don't pass them through to generic image lookup.
                    if ShareURL.matches(url, "pinterest.com", "pin.it", "bsky.app", "streamable.com",
                                        "x.com", "twitter.com", "fxtwitter.com", "vxtwitter.com", "fixupx.com") {
                        throw LinkError.noMedia("此分享页")
                    }
                    name = "此网页"
                    links = WebMediaParser.parse(html, pageURL: url)
                    if ShareURL.matches(url, "bilibili.com", "b23.tv", "weibo.com", "weibo.cn", "youtube.com", "youtu.be") {
                        links.removeAll { $0.kind == .image }
                    }
                }
            }
            try Task.checkCancellation()
            var seen = Set<URL>()
            let valid = links.compactMap { item -> MediaLink? in
                let candidates = ([item.url] + item.alternatives).flatMap {
                    ChineseMediaParser.originalLinks(for: $0, kind: item.kind)
                }
                guard let link = source(candidates, kind: item.kind, referer: item.referer,
                                        isAnimated: item.isAnimated, preview: item.previewURL,
                                        format: item.detectedFormat), seen.insert(link.url).inserted else { return nil }
                return link
            }
            guard !valid.isEmpty else { throw LinkError.noMedia(name) }
            return Array(valid.prefix(100))
        }
    }

    private static func source(_ candidates: [URL], kind: MediaKind, referer: URL?,
                               isAnimated: Bool = false, preview: URL? = nil, format: MediaFormat? = nil) -> MediaLink? {
        let original = kind == .image ? candidates.first.flatMap { TweetMedia.photo($0, size: "orig") } : nil
        let previewURL = preview.flatMap { try? ShareURL.secure($0) }
            ?? original.flatMap { TweetMedia.photo($0, size: "small") }
        let all = (original.map { [$0] } ?? []) + candidates
        var seen = Set<URL>()
        let safe = all.compactMap { try? ShareURL.secure($0) }.filter {
            !ChineseMediaParser.isWatermarked($0) && !TweetMedia.isThumbnail($0) && seen.insert($0).inserted
        }
        guard let first = safe.first else { return nil }
        return MediaLink(url: first, kind: kind, referer: referer.flatMap(ShareURL.origin),
                         isAnimated: isAnimated, alternatives: Array(safe.dropFirst().prefix(3)),
                         previewURL: previewURL, detectedFormat: format)
    }

    // Thumbnail bytes stay in memory and are never used as a fallback for an export.
    static func previewData(_ item: MediaLink, fetch: Fetch? = nil) async throws -> Data {
        let get: Fetch = fetch ?? { url, referer, _ in
            try await MediaTransfer.get(url, referer: referer, destination: nil, progress: nil, purpose: .preview)
        }
        let candidates = [item.previewURL, item.kind == .image ? item.url : nil].compactMap { $0 }
        var tried = Set<URL>()
        for candidate in candidates where tried.insert(candidate).inserted {
            do {
                let (response, _) = try await follow(candidate, referer: item.referer, preview: true, fetch: get)
                guard case .page(let data) = response, data.count <= 4_000_000,
                      MediaFormat.detect(data)?.kind == .image else { continue }
                return data
            } catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation() }
        }
        throw LinkError.invalidFile
    }

    static func download(_ item: MediaLink, to directory: URL, index: Int, progress: Progress? = nil,
                         fetch: Fetch? = nil) async throws -> URL {
        if item.kind == .hls {
            return try await HLSDownloader.save(item, to: directory, index: index, progress: progress, fetch: fetch)
        }
        let transfer: Fetch = fetch ?? { url, origin, path in
            try await MediaTransfer.get(url, referer: origin, destination: path, progress: progress)
        }
        var lastError: Error = LinkError.watermarked
        for candidate in [item.url] + item.alternatives {
            try Task.checkCancellation()
            progress?.completedUnitCount = 0
            progress?.totalUnitCount = -1
            do {
                return try await save(candidate, for: item, in: directory, index: index, fetch: transfer)
            } catch let error as LinkError {
                switch error {
                case .invalidFile, .watermarked, .redirect, .http(403), .http(404), .http(410), .http(500...599):
                    lastError = error
                default: throw error
                }
            } catch let error as URLError where [.timedOut, .cannotFindHost, .cannotConnectToHost].contains(error.code) {
                lastError = error
            }
        }
        try Task.checkCancellation()
        throw lastError
    }

    private static func save(_ candidate: URL, for item: MediaLink, in directory: URL, index: Int,
                             fetch: Fetch) async throws -> URL {
        let part = directory.appendingPathComponent(UUID().uuidString + ".part")
        defer { try? FileManager.default.removeItem(at: part) }
        let (response, _) = try await follow(candidate, referer: item.referer, destination: part, fetch: fetch)
        try Task.checkCancellation()
        guard case .media(let format) = response, format.kind == item.kind else { throw LinkError.invalidFile }
        // AVFoundation may use the local extension to choose a demuxer.
        let typed = part.appendingPathExtension(format.ext)
        try FileManager.default.moveItem(at: part, to: typed)
        defer { try? FileManager.default.removeItem(at: typed) }
        if format.requiresFileTransfer {
            guard try format.validatesVideoContainer(at: typed) else { throw LinkError.invalidFile }
        }
        #if canImport(AVFoundation)
        if item.kind == .image {
            guard let source = CGImageSourceCreateWithURL(typed as CFURL, nil),
                  CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete else {
                throw LinkError.invalidFile
            }
        } else if !format.requiresFileTransfer {
            let asset = AVURLAsset(url: typed, options: [
                AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
            ])
            let tracks = try? await asset.loadTracks(withMediaType: .video)
            try Task.checkCancellation()
            if tracks?.isEmpty != false {
                // A supported container can contain a codec this OS cannot decode.
                // Preserve the original as a file when its structure is present.
                guard try format.validatesVideoContainer(at: typed) else { throw LinkError.invalidFile }
            }
        }
        #endif
        try Task.checkCancellation()
        let name = String(format: "iToolbox-%03d", index) + "." + format.ext
        let file = directory.appendingPathComponent(name)
        do { try FileManager.default.moveItem(at: typed, to: file) }
        catch { throw LinkError.storage }
        return file
    }

    private static func pageRequest(for url: URL) throws -> URL {
        if let mapped = PublicPostExtractor.request(for: url) ?? PinterestExtractor.request(for: url)
            ?? ParseVideoExtractor.request(for: url) {
            return try ShareURL.secure(mapped)
        }
        return ShareURL.requestURL(for: url)
    }

    static func follow(_ url: URL, referer: URL? = nil, destination: URL? = nil,
                       preview: Bool = false, fetch: Fetch) async throws -> (MediaResponse, URL) {
        var next = url
        var visited = Set<URL>()
        for _ in 0..<9 {
            try Task.checkCancellation()
            var target = try ShareURL.secure(next)
            if destination != nil && TweetMedia.isThumbnail(target) { throw LinkError.invalidFile }
            if !preview && ChineseMediaParser.isWatermarked(target) {
                // A CDN can redirect a clean-looking URL to a marked rendition. Never save that.
                guard destination == nil else { throw LinkError.watermarked }
                let possible = [MediaKind.image, .video].flatMap { ChineseMediaParser.originalLinks(for: target, kind: $0) }
                guard let clean = possible.first(where: { !ChineseMediaParser.isWatermarked($0) }) else {
                    throw LinkError.watermarked
                }
                target = try ShareURL.secure(clean)
            }
            let request = destination == nil && !preview ? try pageRequest(for: target) : target
            guard visited.insert(request).inserted else { throw LinkError.redirect }
            let result = try await fetch(request, referer, destination)
            guard case .redirect(let redirect) = result else { return (result, request) }
            next = redirect
        }
        throw LinkError.redirect
    }
}
