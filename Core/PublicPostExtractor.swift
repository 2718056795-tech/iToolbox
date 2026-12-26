import Foundation

/// Translates public post URLs and consumes their public API responses. Network I/O and file validation stay in the resolver.
enum PublicPostExtractor {
    private typealias Object = [String: Any]
    private static let streamableAPI = "ajax.streamable.com"
    private static let blueskyAPI = "public.api.bsky.app"
    private static let blueskyMethod = "/xrpc/app.bsky.feed.getPostThread"

    static func request(for url: URL) -> URL? {
        guard let url = try? ShareURL.secure(url), let parts = pathComponents(url) else { return nil }
        switch url.host?.lowercased() {
        case "streamable.com", "www.streamable.com":
            guard let id = streamableID(parts) else { return nil }
            return URL(string: "https://\(streamableAPI)/videos/\(id)")
        case "bsky.app", "www.bsky.app", "main.bsky.dev", "www.main.bsky.dev":
            guard parts.count == 4, parts[0] == "profile", parts[2] == "post",
                  let post = BlueskyPost(actor: parts[1], record: parts[3]) else { return nil }
            var request = URLComponents()
            request.scheme = "https"
            request.host = blueskyAPI
            request.path = blueskyMethod
            request.queryItems = [URLQueryItem(name: "uri", value: post.uri),
                                  URLQueryItem(name: "depth", value: "0"),
                                  URLQueryItem(name: "parentHeight", value: "0")]
            return request.url
        default: return nil
        }
    }

    static func parse(_ data: Data, responseURL: URL) throws -> [MediaLink]? {
        switch responseURL.host?.lowercased() {
        case streamableAPI:
            let responseURL = try ShareURL.secure(responseURL)
            guard let path = pathComponents(responseURL), path.count == 2,
                  path[0] == "videos", isStreamableCode(path[1]) else { throw LinkError.noMedia("Streamable") }
            return try streamable(object(data, platform: "Streamable"), requestedCode: path[1])
        case blueskyAPI:
            let responseURL = try ShareURL.secure(responseURL)
            guard responseURL.path == blueskyMethod,
                  let query = URLComponents(url: responseURL, resolvingAgainstBaseURL: false)?.queryItems,
                  let uri = query.first(where: { $0.name == "uri" })?.value,
                  query.filter({ $0.name == "uri" }).count == 1,
                  let requested = BlueskyPost(uri: uri) else { throw LinkError.noMedia("Bluesky") }
            return try bluesky(object(data, platform: "Bluesky"), requested: requested)
        default: return nil
        }
    }

    // Public endpoint, status and rendition fields adapted from yt-dlp (Unlicense).
    // https://github.com/yt-dlp/yt-dlp/blob/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/extractor/streamable.py
    private static func streamable(_ object: Object, requestedCode: String) throws -> [MediaLink] {
        guard integer(object["status"]) == 2, let files = object["files"] as? Object else {
            throw LinkError.noMedia("Streamable")
        }
        if let code = object["shortcode"] {
            guard let code = code as? String, isStreamableCode(code),
                  code.caseInsensitiveCompare(requestedCode) == .orderedSame else {
                throw LinkError.noMedia("Streamable")
            }
        }
        let variants = files.compactMap { key, raw -> StreamableVariant? in
            guard let entry = raw as? Object, let url = mediaURL(entry["url"]),
                  ShareURL.matches(url, "streamable.com") else { return nil }
            let ext = url.pathExtension.lowercased()
            let kind: MediaKind
            if ["mp4", "mov", "m4v", "webm"].contains(ext) || (ext.isEmpty && key.hasPrefix("mp4")) {
                kind = .video
            } else if ext == "m3u8" {
                kind = .hls
            } else {
                return nil
            }
            return StreamableVariant(key: key, url: url, kind: kind, height: integer(entry["height"]) ?? 0,
                                     width: integer(entry["width"]) ?? 0, bitrate: integer(entry["bitrate"]) ?? 0)
        }
        let ordered = variants.sorted(by: StreamableVariant.precedes)
        guard let primary = ordered.first else {
            throw LinkError.noMedia("Streamable")
        }
        var seen: Set<URL> = [primary.url]
        let alternatives = ordered.filter { $0.kind == primary.kind }
            .compactMap { seen.insert($0.url).inserted ? $0.url : nil }
        let fallback = primary.kind == .video ? ordered.first(where: { $0.kind == .hls })?.url : nil
        let preview = mediaURL(object["thumbnail_url"]).flatMap { url in
            ShareURL.matches(url, "streamable.com") && isImage(url) ? url : nil
        }
        return [MediaLink(url: primary.url, kind: primary.kind, referer: origin("streamable.com"),
                          alternatives: Array(alternatives.prefix(3)), previewURL: preview, fallbackPlaylist: fallback)]
    }

    private struct StreamableVariant {
        let key: String
        let url: URL
        let kind: MediaKind
        let height: Int
        let width: Int
        let bitrate: Int

        static func precedes(_ left: Self, _ right: Self) -> Bool {
            if left.kind != right.kind { return left.kind == .video }
            if left.height != right.height { return left.height > right.height }
            if left.width != right.width { return left.width > right.width }
            if left.bitrate != right.bitrate { return left.bitrate > right.bitrate }
            if (left.key == "mp4") != (right.key == "mp4") { return left.key == "mp4" }
            return left.key < right.key
        }
    }

    // Public post thread and video embed handling adapted from yt-dlp (Unlicense).
    // https://github.com/yt-dlp/yt-dlp/blob/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/extractor/bluesky.py
    private static func bluesky(_ object: Object, requested: BlueskyPost) throws -> [MediaLink] {
        guard let thread = object["thread"] as? Object, let post = thread["post"] as? Object,
              let uri = post["uri"] as? String, let returned = BlueskyPost(uri: uri),
              requested.matches(returned, author: post["author"] as? Object),
              let embed = post["embed"] as? Object else { throw LinkError.noMedia("Bluesky") }
        // In recordWithMedia, only the media at this post's level belongs to this post.
        let media = embed["$type"] as? String == "app.bsky.embed.recordWithMedia#view"
            ? (embed["media"] as? Object ?? [:]) : embed
        let referer = origin("bsky.app")
        switch media["$type"] as? String {
        case "app.bsky.embed.images#view":
            var seen = Set<URL>()
            let images: [MediaLink] = (media["images"] as? [Object] ?? []).prefix(4).compactMap { image in
                guard let fullsize = blueskyImage(image["fullsize"], prefix: "/img/feed_fullsize/"),
                      seen.insert(fullsize).inserted else { return nil }
                let preview = blueskyImage(image["thumb"], prefix: "/img/feed_thumbnail/")
                return MediaLink(url: fullsize, kind: .image, referer: referer, previewURL: preview)
            }
            if !images.isEmpty { return images }
        case "app.bsky.embed.video#view":
            if let url = blueskyVideo(media["playlist"]), url.pathExtension.lowercased() == "m3u8" {
                let preview = blueskyVideo(media["thumbnail"]).flatMap { isImage($0) ? $0 : nil }
                // The normal HLS downloader checks the finished VOD playlist and rejects encryption.
                return [MediaLink(url: url, kind: .hls, referer: referer, previewURL: preview)]
            }
        default: break
        }
        throw LinkError.noMedia("Bluesky")
    }

    private struct BlueskyPost {
        let actor: String
        let record: String
        var uri: String { "at://\(actor)/app.bsky.feed.post/\(record)" }

        init?(actor: String, record: String) {
            guard actor.utf8.count <= 253, (1...128).contains(record.utf8.count),
                  record.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
            if actor.hasPrefix("did:") {
                guard actor.range(of: #"^did:[a-z0-9]+:[A-Za-z0-9._-]+(?::[A-Za-z0-9._-]+)*$"#,
                                  options: .regularExpression) != nil else { return nil }
                self.actor = actor
            } else {
                guard actor.range(of: #"^(?:[A-Za-z0-9][A-Za-z0-9-]{0,62}\.)+[A-Za-z]{2,63}$"#,
                                  options: .regularExpression) != nil else { return nil }
                self.actor = actor.lowercased()
            }
            self.record = record
        }

        init?(uri: String) {
            guard uri.hasPrefix("at://") else { return nil }
            let parts = uri.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[1] == "app.bsky.feed.post" else { return nil }
            self.init(actor: String(parts[0]), record: String(parts[2]))
        }

        func matches(_ returned: Self, author: Object?) -> Bool {
            guard record == returned.record else { return false }
            if let did = author?["did"] as? String, returned.actor.hasPrefix("did:"), returned.actor != did { return false }
            return actor == returned.actor || (!actor.hasPrefix("did:") && (author?["handle"] as? String)?.lowercased() == actor)
        }
    }

    private static func blueskyImage(_ value: Any?, prefix: String) -> URL? {
        guard let url = mediaURL(value), url.host?.lowercased() == "cdn.bsky.app",
              url.path.hasPrefix(prefix), url.path.count > prefix.count else { return nil }
        return url
    }

    private static func blueskyVideo(_ value: Any?) -> URL? {
        guard let url = mediaURL(value), ["video.bsky.app", "video.cdn.bsky.app"].contains(url.host?.lowercased() ?? ""),
              url.path.hasPrefix("/watch/") else { return nil }
        return url
    }

    private static func streamableID(_ parts: [String]) -> String? {
        switch parts.count {
        case 1: return isStreamableCode(parts[0]) ? parts[0] : nil
        case 2 where ["e", "s"].contains(parts[0]), 3 where parts[0] == "s":
            return isStreamableCode(parts[1]) ? parts[1] : nil
        default: return nil
        }
    }

    private static func isStreamableCode(_ value: String) -> Bool {
        (1...32).contains(value.utf8.count) && value.range(of: #"^[A-Za-z0-9_]+$"#, options: .regularExpression) != nil
    }

    private static func pathComponents(_ url: URL) -> [String]? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let encoded = components.percentEncodedPath.lowercased()
        guard !encoded.contains("%2f"), !encoded.contains("%5c") else { return nil }
        let path = components.path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.first?.isEmpty == true else { return nil }
        let segments = path.last?.isEmpty == true ? path.dropFirst().dropLast() : path.dropFirst()
        guard !segments.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return segments.map(String.init)
    }

    private static func object(_ data: Data, platform: String) throws -> Object {
        try Task.checkCancellation()
        guard data.count <= 6 * 1024 * 1024 else { throw LinkError.oversized }
        guard let result = (try? JSONSerialization.jsonObject(with: data)) as? Object else { throw LinkError.noMedia(platform) }
        return result
    }

    private static func mediaURL(_ value: Any?) -> URL? {
        guard let raw = value as? String, raw.utf8.count <= 16_384,
              let url = URL(string: raw.hasPrefix("//") ? "https:" + raw : raw) else { return nil }
        return try? ShareURL.secure(url)
    }

    private static func isImage(_ url: URL) -> Bool {
        ["jpg", "jpeg", "png", "webp", "avif"].contains(url.pathExtension.lowercased())
    }

    private static func origin(_ domain: String) -> URL? {
        URL(string: "https://\(domain)/").flatMap(ShareURL.origin)
    }

    private static func integer(_ value: Any?) -> Int? {
        (value as? Int) ?? (value as? String).flatMap(Int.init)
    }
}
