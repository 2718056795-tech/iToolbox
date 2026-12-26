import Foundation

enum MediaKind: Hashable, Sendable { case image, video, hls }

struct MediaLink: Identifiable, Hashable, Sendable {
    let url: URL
    let kind: MediaKind
    let referer: URL?
    let isAnimated: Bool
    let alternatives: [URL]
    /// A public HLS rendition of this same video, distinct from alternative file URLs.
    let fallbackPlaylist: URL?
    let previewURL: URL?
    let detectedFormat: MediaFormat?
    var id: URL { url }
    // X serves animated GIFs as silent MP4. Keep them available to the
    // downloader but don't let one mask a later video in the same post.
    var fileOnly: Bool {
        detectedFormat?.requiresFileTransfer ?? (kind == .video && MediaFormat.requiresFileTransfer(url.pathExtension))
    }
    var canTranscribe: Bool { kind != .image && !isAnimated && !fileOnly }

    init(url: URL, kind: MediaKind, referer: URL?, isAnimated: Bool = false, alternatives: [URL] = [],
         previewURL: URL? = nil, detectedFormat: MediaFormat? = nil, fallbackPlaylist: URL? = nil) {
        self.url = url
        self.kind = kind
        self.referer = referer
        self.isAnimated = isAnimated
        self.alternatives = alternatives
        self.fallbackPlaylist = fallbackPlaylist
        self.previewURL = previewURL
        self.detectedFormat = detectedFormat
    }
}

enum LinkError: Error, LocalizedError {
    case watermarked, retryLater, serviceUnavailable(Int)
    case invalid, redirect, oversized, invalidFile, tooLarge, storage, noMedia(String), http(Int)

    var errorDescription: String? {
        switch self {
        case .retryLater, .serviceUnavailable: return "网站暂时无法提供内容，请稍后重试。"
        case .watermarked: return "未找到可用的无水印原文件，已跳过带平台水印的版本。请尝试重新分享原帖。"
        case .invalid: return "请粘贴包含完整网址的公开分享链接，仅支持 HTTPS 公网域名。"
        case .redirect: return "链接跳转异常，请尝试原帖的完整地址。"
        case .oversized: return "页面过大，无法解析。请换用作品分享链接或媒体直链。"
        case .invalidFile: return "未收到支持的媒体文件，可能是登录页、已过期的地址或分段视频。"
        case .tooLarge: return "单个媒体文件不能超过 512 MB。"
        case .storage: return "无法保存临时文件，请检查设备可用空间。"
        case .noMedia(let name):
            if name == "小红书" || name == "抖音" {
                return "\(name)未提供可下载的无水印源文件。请确认作品公开可访问，或重新复制分享链接。"
            }
            return "\(name)未提供可直接下载的公开图片或视频。请检查帖子是否需登录、已失效或仅支持在线播放。"
        case .http(401), .http(403), .http(412): return "网站限制了访问，可能需要登录或重新复制分享链接。"
        case .http(404), .http(410): return "没有找到内容，请检查链接是否已过期或作品已删除。"
        case .http(429): return "网站暂时限制了访问频率，请稍后再试。"
        case .http(let status): return "网站未能返回内容（HTTP \(status)），请稍后再试。"
        }
    }

    // Honor short Retry-After hints (RFC 9110 §10.2.3). For long waits,
    // HTTP dates and unrecognized hints leave a retry to the user.
    static func responseFailure(status: Int, retryAfter: String?) -> Self {
        guard (500...599).contains(status), let retryAfter else { return .http(status) }
        let hint = retryAfter.trimmingCharacters(in: .whitespaces)
        guard [500, 502, 503, 504].contains(status), hint.utf8.allSatisfy({ (48...57).contains($0) }),
              let seconds = Int(hint), (0...8).contains(seconds) else { return .retryLater }
        return .serviceUnavailable(seconds)
    }
}

enum ShareURL {
    static func extract(_ text: String) throws -> URL {
        // A sharing caption may contain whitespace, Chinese punctuation or a short code.
        guard text.utf8.count <= 65_536 else { throw LinkError.invalid }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"(?i)^https?://[^\s<>"“”‘’「」【】（）。，、；！？]+$"#, options: .regularExpression) != nil,
           let standalone = URL(string: trimmed) {
            return try secure(standalone)
        }
        let pattern = #"(?i)https?://[^\s<>"“”‘’「」【】（）。，、；！？\p{Han}]+"#
        guard let match = text.range(of: pattern, options: .regularExpression),
              let url = URL(string: String(text[match]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!')]}"))) else {
            throw LinkError.invalid
        }
        return try secure(url)
    }

    // Apply the same rules to page links, redirect targets and URLs extracted from untrusted metadata.
    static func secure(_ url: URL) throws -> URL {
        guard url.absoluteString.utf8.count <= 16_384,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              let host = parts.host?.lowercased(), host.utf8.count <= 253,
              host.range(of: #"^(?:[a-z0-9][a-z0-9-]{0,62}\.)+[a-z]{2,63}$"#, options: .regularExpression) != nil,
              !["local", "localhost", "internal", "lan", "home.arpa", "onion"].contains(where: { host == $0 || host.hasSuffix("." + $0) })
        else { throw LinkError.invalid }
        parts.scheme = "https"
        parts.fragment = nil
        guard let result = parts.url else { throw LinkError.invalid }
        return result
    }

    static func matches(_ url: URL, _ domains: String...) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func origin(_ url: URL) -> URL? {
        guard let host = try? secure(url).host else { return nil }
        return URL(string: "https://\(host)/")
    }

    static func isRed(_ url: URL) -> Bool {
        matches(url, "xiaohongshu.com", "xhslink.com", "xhslink.cn", "rednote.com")
    }

    static func isDouyin(_ url: URL) -> Bool {
        matches(url, "douyin.com", "iesdouyin.com")
    }

    static func requestURL(for url: URL) -> URL {
        let parts = url.pathComponents
        if matches(url, "x.com", "twitter.com", "fxtwitter.com", "fixupx.com", "vxtwitter.com"),
           !matches(url, "api.fxtwitter.com"),
           let status = parts.firstIndex(where: { $0 == "status" || $0 == "statuses" }),
           parts.indices.contains(status + 1), numericID(parts[status + 1]),
           let query = URL(string: "https://api.fxtwitter.com/status/" + parts[status + 1]) {
            return query
        }
        if matches(url, "douyin.com") {
            let modal = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "modal_id" }?.value
            var id = modal
            if let index = parts.firstIndex(where: { ["video", "note", "slides"].contains($0) }),
               parts.indices.contains(index + 1) {
                id = parts[index + 1]
            }
            if let id, numericID(id), let share = URL(string: "https://www.iesdouyin.com/share/video/\(id)/") {
                return share
            }
        }
        return url
    }

    private static func numericID(_ value: String) -> Bool {
        (1...22).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
    }
}

enum TweetMedia {
    private typealias Object = [String: Any]

    static func parse(_ data: Data) throws -> [MediaLink] {
        guard let response = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw LinkError.noMedia("X")
        }
        if let code = response["code"] as? Int, code != 200 { throw LinkError.http(code) }
        guard let tweet = response["tweet"] as? Object, let media = tweet["media"] as? Object else { return [] }
        let photos = media["photos"] as? [Object] ?? []
        let videos = media["videos"] as? [Object] ?? []
        let items = media["all"] as? [Object] ?? photos + videos
        return items.compactMap { item in
            guard let type = item["type"] as? String else { return nil }
            switch type {
            case "photo", "image":
                return link(item, .image)
            case "video", "gif", "animated_gif":
                let variants = (item["variants"] as? [Object] ?? []).filter { $0["content_type"] as? String == "video/mp4" }
                let ordered = variants.sorted { ($0["bitrate"] as? Int ?? 0) > ($1["bitrate"] as? Int ?? 0) }
                guard let file = (ordered + [item]).compactMap({ link($0, .video) }).first else { return nil }
                let cover = (item["thumbnail_url"] as? String).flatMap { URL(string: $0) }
                let preview = cover.flatMap { ShareURL.matches($0, "twimg.com") ? $0 : nil }
                return MediaLink(url: file.url, kind: file.kind, referer: nil, isAnimated: type != "video",
                                 previewURL: preview)
            default: return nil
            }
        }
    }

    private static func link(_ entry: Object, _ kind: MediaKind) -> MediaLink? {
        guard let value = entry["url"] as? String, let url = URL(string: value),
              ShareURL.matches(url, "twimg.com"), url.pathExtension.lowercased() != "m3u8" else { return nil }
        return MediaLink(url: url, kind: kind, referer: nil)
    }

    static func isThumbnail(_ url: URL) -> Bool {
        guard url.host?.lowercased() == "pbs.twimg.com", url.path.hasPrefix("/media/"),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let path = parts.path.lowercased()
        if path.hasSuffix(":small") || path.hasSuffix(":thumb") { return true }
        return parts.queryItems?.contains {
            $0.name == "name" && ["small", "thumb"].contains($0.value?.lowercased() ?? "")
        } == true
    }

    // Ask X's public image CDN for the uploaded size instead of the feed thumbnail.
    static func photo(_ url: URL, size: String) -> URL? {
        guard url.host?.lowercased() == "pbs.twimg.com", url.path.hasPrefix("/media/"),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var query = parts.queryItems ?? []
        query.removeAll { $0.name == "name" }
        if let colon = parts.path.lastIndex(of: ":") {
            parts.path = String(parts.path[..<colon])
        }
        query.append(URLQueryItem(name: "name", value: size))
        parts.queryItems = query
        return parts.url
    }
}
