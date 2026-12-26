import Foundation
#if canImport(AVFoundation)
import AVFoundation
import ImageIO
#endif

enum MediaResolver {
    typealias Fetch = (URL, URL?, URL?) async throws -> MediaResponse

    // Only a picker where the user can see and select the source should surface
    // quote attachments. Automatic consumers such as Notes stay on the given post.
    static func resolve(_ text: String, includeQuote: Bool = false,
                        fetch: Fetch = MediaTransfer.get) async throws -> [MediaLink] {
        let initial = try ShareURL.extract(text)
        guard !ShareURL.isPreviewOnly(initial) else { throw LinkError.previewOnly }
        // A pasted preview identifies the source without probing a single CDN. Keep the
        // lightweight preview for the grid and all source hosts for download retries.
        if ChineseMediaParser.isRedPreview(initial) || TweetMedia.isResizedPhoto(initial) {
            let candidates = ChineseMediaParser.originalLinks(for: initial, kind: .image)
            guard let item = source(candidates, kind: .image, referer: nil, preview: initial) else {
                throw LinkError.watermarked
            }
            return [item]
        }
        var originalSite = postSite(for: initial)
        var expectedPost = ShareURL.xPostID(initial)
        let (response, url) = try await follow(pinterestCanonicalURL(initial) ?? initial) { request, referer, destination in
            if originalSite == nil { originalSite = postSite(for: request) }
            if let id = ShareURL.xPostID(request) {
                guard expectedPost == nil || expectedPost == id else { throw LinkError.noMedia("X") }
                expectedPost = id
            }
            let response = try await fetch(request, referer, destination)
            guard case .redirect(let target) = response else { return response }
            // Title aliases are in the JSON. Neither single-item endpoint
            // should send us to a different page, instance, or thumbnail.
            if originalSite == .commons || originalSite == .mastodon { throw LinkError.redirect }
            if originalSite == .x, expectedPost != nil {
                guard ShareURL.xPostID(target) == expectedPost ||
                        TweetMedia.photo(target, size: "orig") != nil ||
                        target.host?.lowercased() == "video.twimg.com" else {
                    throw LinkError.noMedia("X")
                }
            }
            if let originalSite, let newSite = postSite(for: target), originalSite != newSite {
                throw LinkError.noMedia("此分享页")
            }
            return .redirect(pinterestCanonicalURL(target) ?? target)
        }
        try Task.checkCancellation()
        switch response {
        case .media(let format):
            if let originalSite, !directMedia(url, kind: format.kind, belongsTo: originalSite) {
                throw LinkError.noMedia("此分享页")
            }
            let sourceURL = originalSite == .x && format.kind == .image ? TweetMedia.photo(url, size: "orig") ?? url : url
            let candidates = ChineseMediaParser.originalLinks(for: sourceURL, kind: format.kind)
            guard let original = source(candidates, kind: format.kind, referer: nil, format: format) else {
                throw LinkError.watermarked
            }
            return [original]
        case .redirect: throw LinkError.redirect
        case .page(let data):
            if HLSDownloader.isPlaylist(data) {
                if let originalSite, !directMedia(url, kind: .hls, belongsTo: originalSite) {
                    throw LinkError.noMedia("此分享页")
                }
                // Reject unsupported direct playlists before presenting a Save button.
                _ = try HLSPlaylist.parse(data, pageURL: url)
                return [MediaLink(url: url, kind: .hls, referer: nil)]
            }
            var links: [MediaLink]
            let name: String
            if let attachments = try MastodonExtractor.parse(data, responseURL: url) {
                name = "mastodon.social"
                links = attachments
            } else if let originals = try CommonsExtractor.parse(data, responseURL: url) {
                name = "维基共享资源"
                links = originals
            } else if let posts = try PublicPostExtractor.parse(data, responseURL: url) {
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
                guard let expectedPost else { throw LinkError.noMedia(name) }
                do { links = try TweetAttachments.parse(data, expectedID: expectedPost, includeQuote: includeQuote) }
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
                    if originalSite != nil || postSite(for: url) != nil {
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
                                        format: item.detectedFormat, fallback: item.fallbackPlaylist,
                                        origin: item.origin, originalBytes: item.originalBytes),
                      seen.insert(link.url).inserted else { return nil }
                return link
            }
            guard !valid.isEmpty else { throw LinkError.noMedia(name) }
            return Array(valid.prefix(100))
        }
    }

    private enum PostSite: Equatable {
        case bluesky, streamable, haokan, cctv, pinterest, kuaishou, x, red, douyin, commons, mastodon
    }

    private static func postSite(for url: URL) -> PostSite? {
        if CommonsExtractor.isSite(url) { return .commons }
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "mastodon.social": return .mastodon
        case "bsky.app", "www.bsky.app", "public.api.bsky.app", "main.bsky.dev", "www.main.bsky.dev": return .bluesky
        case "streamable.com", "www.streamable.com", "ajax.streamable.com": return .streamable
        case "haokan.baidu.com": return .haokan
        case "tv.cctv.com", "vdn.apps.cntv.cn": return .cctv
        default: break
        }
        if ShareURL.matches(url, "pinterest.com", "pin.it") || isPinterestCountryHost(host) { return .pinterest }
        if ShareURL.matches(url, "kuaishou.com", "gifshow.com") { return .kuaishou }
        if ShareURL.matches(url, "x.com", "twitter.com", "fxtwitter.com", "vxtwitter.com", "fixupx.com") { return .x }
        if ShareURL.isRed(url) { return .red }
        if ShareURL.isDouyin(url) { return .douyin }
        return nil
    }

    private static func isPinterestCountryHost(_ host: String) -> Bool {
        ["pinterest.co.uk", "pinterest.com.au", "pinterest.ca", "pinterest.de", "pinterest.fr", "pinterest.es",
         "pinterest.it", "pinterest.jp", "pinterest.com.mx", "pinterest.com.br"].contains(
            host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
         )
    }

    private static func pinterestCanonicalURL(_ url: URL) -> URL? {
        guard let safe = try? ShareURL.secure(url), isPinterestCountryHost(safe.host?.lowercased() ?? ""),
              var canonical = URLComponents(url: safe, resolvingAgainstBaseURL: false) else { return nil }
        canonical.host = "www.pinterest.com"
        guard let page = canonical.url, PinterestExtractor.request(for: page) != nil else { return nil }
        return page
    }

    private static func directMedia(_ url: URL, kind: MediaKind, belongsTo site: PostSite) -> Bool {
        switch site {
        case .commons, .mastodon:
            return false // A page must resolve to a checked, single-source API record.
        case .bluesky:
            let host = url.host?.lowercased() ?? ""
            if kind == .image { return host == "cdn.bsky.app" && url.path.hasPrefix("/img/feed_fullsize/") }
            return kind == .hls && ["video.bsky.app", "video.cdn.bsky.app"].contains(host) && url.path.hasPrefix("/watch/")
        case .streamable:
            return ShareURL.matches(url, "streamable.com")
                && (kind == .video || (kind == .hls && url.pathExtension.lowercased() == "m3u8"))
        case .haokan:
            return kind == .video && ShareURL.matches(url, "bdstatic.com")
        case .cctv:
            return kind == .hls && ShareURL.matches(url, "hls.cntv.cdn20.com", "cntv.cn", "cctv.com")
        case .pinterest:
            return kind == .video && ShareURL.matches(url, "pinimg.com") && url.path.hasPrefix("/videos/")
        case .kuaishou:
            return kind == .video && ShareURL.matches(url, "kwimgs.com", "yximgs.com", "ks-cdn.com", "kwaicdn.com", "gifshow.com")
        case .x:
            if kind == .image { return TweetMedia.photo(url, size: "orig") != nil }
            return kind == .video && url.host?.lowercased() == "video.twimg.com"
        case .red:
            return kind != .image && ShareURL.matches(url, "xiaohongshu.com", "rednote.com", "rednotecdn.com", "xhscdn.com")
        case .douyin:
            return kind != .image && ShareURL.matches(url, "douyin.com", "iesdouyin.com", "amemv.com", "snssdk.com",
                                                      "douyinpic.com", "douyinvod.com", "byteimg.com", "pstatp.com")
        }
    }

    private static func source(_ candidates: [URL], kind: MediaKind, referer: URL?,
                               isAnimated: Bool = false, preview: URL? = nil, format: MediaFormat? = nil,
                               fallback: URL? = nil, origin: MediaOrigin = .original, originalBytes: Int? = nil) -> MediaLink? {
        let original = kind == .image ? candidates.first.flatMap { TweetMedia.photo($0, size: "orig") } : nil
        let previewURL = preview.flatMap { try? ShareURL.secure($0) }
            ?? original.flatMap { TweetMedia.photo($0, size: "small") }
        let all = (original.map { [$0] } ?? []) + candidates
        var seen = Set<URL>()
        let safe = all.compactMap { try? ShareURL.secure($0) }.filter {
            !ChineseMediaParser.isWatermarked($0) && !TweetMedia.isResizedPhoto($0)
                && !ShareURL.isPreviewOnly($0) && seen.insert($0).inserted
        }
        guard let first = safe.first else { return nil }
        return MediaLink(url: first, kind: kind, referer: referer.flatMap(ShareURL.origin),
                         isAnimated: isAnimated, alternatives: Array(safe.dropFirst().prefix(3)),
                         previewURL: previewURL, detectedFormat: format,
                         fallbackPlaylist: fallback.flatMap { try? ShareURL.secure($0) },
                         origin: origin, originalBytes: originalBytes)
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
        let transfer: Fetch = fetch ?? { url, origin, path in
            try await MediaTransfer.get(url, referer: origin, destination: path, progress: progress)
        }
        var lastError: Error = LinkError.watermarked
        let sources = ([item.url] + item.alternatives).map { ($0, item.kind) }
            + (item.fallbackPlaylist.map { [($0, MediaKind.hls)] } ?? [])
        for (candidate, kind) in sources {
            try Task.checkCancellation()
            progress?.completedUnitCount = 0
            progress?.totalUnitCount = -1
            do {
                if kind == .hls {
                    progress?.kind = nil
                    let stream = MediaLink(url: candidate, kind: .hls, referer: item.referer)
                    return try await HLSDownloader.save(stream, to: directory, index: index, progress: progress, fetch: fetch)
                }
                return try await save(candidate, for: item, in: directory, index: index, fetch: transfer)
            } catch let error as LinkError {
                switch error {
                case .invalidFile, .watermarked, .previewOnly, .redirect, .http(403), .http(404), .http(410), .http(500...599):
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
        if let expected = item.originalBytes {
            let values = try part.resourceValues(forKeys: [.fileSizeKey])
            guard expected == values.fileSize else { throw LinkError.invalidFile }
        }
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
        #else
        if item.kind == .video && !format.requiresFileTransfer {
            guard try format.validatesVideoContainer(at: typed) else { throw LinkError.invalidFile }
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
        if url.host?.lowercased() == "mastodon.social" {
            guard let request = MastodonExtractor.request(for: url) else { throw LinkError.noMedia("mastodon.social") }
            return try ShareURL.secure(request)
        }
        if CommonsExtractor.isSite(url) {
            guard let request = CommonsExtractor.request(for: url) else { throw LinkError.noMedia("维基共享资源文件页") }
            return try ShareURL.secure(request)
        }
        if postSite(for: url) == .x && ShareURL.xPostID(url) == nil {
            throw LinkError.noMedia("X 公开帖子")
        }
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
        var retries = 0
        for _ in 0..<9 {
            try Task.checkCancellation()
            var target = try ShareURL.secure(next)
            if !preview && ShareURL.isPreviewOnly(target) { throw LinkError.previewOnly }
            if destination != nil && TweetMedia.isResizedPhoto(target) { throw LinkError.invalidFile }
            // Keep an X preview tied to the displayed attachment across redirects.
            if preview, url.host?.lowercased() == "pbs.twimg.com",
               target.host?.lowercased() != "pbs.twimg.com" ||
               TweetMedia.assetPath(url) != TweetMedia.assetPath(target) {
                throw LinkError.invalidFile
            }
            // These CDNs identify the original by its path. Do not store an
            // avatar, thumbnail, or a different attachment after a redirect.
            if destination != nil, let host = url.host?.lowercased(),
               ["pbs.twimg.com", "video.twimg.com", "upload.wikimedia.org", "files.mastodon.social"].contains(host),
               host != target.host?.lowercased() || url.path != target.path {
                throw LinkError.invalidFile
            }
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
            // yt-dlp downloader/{fragment,http}.py: retry the failed request before
            // appending any bytes. Share a small budget across redirects. Never
            // restart a large file write, skip a segment or retry a denied request.
            let result: MediaResponse
            while true {
                try Task.checkCancellation()
                do {
                    result = try await fetch(request, referer, destination)
                    break
                } catch {
                    try Task.checkCancellation()
                    guard !preview, destination == nil, retries < 2 else { throw error }
                    var delay: UInt64 = retries == 0 ? 500_000_000 : 1_500_000_000
                    switch error {
                    case LinkError.serviceUnavailable(let seconds) where (0...8).contains(seconds):
                        delay = max(delay, UInt64(seconds) * 1_000_000_000)
                    case LinkError.http(500), LinkError.http(502), LinkError.http(503), LinkError.http(504):
                        break
                    case let failure as URLError where failure.code == .networkConnectionLost:
                        break
                    default: throw error
                    }
                    retries += 1
                    try await Task.sleep(nanoseconds: delay)
                }
            }
            try Task.checkCancellation()
            guard case .redirect(let redirect) = result else { return (result, request) }
            next = redirect
        }
        throw LinkError.redirect
    }
}
