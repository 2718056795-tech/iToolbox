import Foundation

enum MediaKind: Hashable, Sendable { case image, video, hls }

enum MediaOrigin: Hashable, Sendable {
    case original
    case quoted(String?)
    case reposted(String?)

    var isQuote: Bool {
        if case .quoted = self { return true }
        return false
    }
}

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
    let origin: MediaOrigin
    /// Present only when the source publishes the exact original byte count.
    let originalBytes: Int?
    var id: URL { url }
    // X GIFs and Mastodon GIFV are silent videos. Keep them available for
    // saving but don't let them mask a later video in the same post.
    var fileOnly: Bool {
        detectedFormat?.requiresFileTransfer ?? (kind == .video && MediaFormat.requiresFileTransfer(url.pathExtension))
    }
    var canTranscribe: Bool { kind != .image && !isAnimated && !fileOnly }

    init(url: URL, kind: MediaKind, referer: URL?, isAnimated: Bool = false, alternatives: [URL] = [],
         previewURL: URL? = nil, detectedFormat: MediaFormat? = nil, fallbackPlaylist: URL? = nil,
         origin: MediaOrigin = .original, originalBytes: Int? = nil) {
        self.url = url
        self.kind = kind
        self.referer = referer
        self.isAnimated = isAnimated
        self.alternatives = alternatives
        self.fallbackPlaylist = fallbackPlaylist
        self.previewURL = previewURL
        self.detectedFormat = detectedFormat
        self.origin = origin
        self.originalBytes = originalBytes
    }
}

enum LinkError: Error, LocalizedError {
    case watermarked, previewOnly, retryLater, serviceUnavailable(Int)
    case invalid, redirect, oversized, invalidFile, tooLarge, storage, noMedia(String), http(Int)

    var errorDescription: String? {
        switch self {
        case .retryLater, .serviceUnavailable: return "网站暂时无法提供内容，请稍后重试。"
        case .watermarked: return "未找到可用的无水印原文件，已跳过带平台水印的版本。请尝试重新分享原帖。"
        case .previewOnly: return "链接指向缩略图。请粘贴原帖、文件页或原件链接。"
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
            if name == "维基共享资源文件页" || name == "维基共享资源" {
                return "没有找到可下载的原件。请复制维基共享资源中单个文件的 File: 页面链接。"
            }
            if name == "X" || name == "X 公开帖子" {
                return "这条 X 链接没有可下载的公开附件。请使用具体的帖子链接，并确认原帖可访问。"
            }
            if name == "mastodon.social" || name == "Mastodon" {
                return "请使用 mastodon.social 本站公开原帖的链接。转发、敏感内容及其他实例的帖子暂不支持。"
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
           let standalone = pastedURL(trimmed) {
            return try secure(standalone)
        }
        let pattern = #"(?i)https?://(?:commons(?:\.m)?\.wikimedia\.org/(?:wiki/|w/index\.php\?)[^\s<>"“”‘’「」【】（）。，、；！？]+|[^\s<>"“”‘’「」【】（）。，、；！？\p{Han}]+)"#
        guard let match = text.range(of: pattern, options: .regularExpression),
              let url = pastedURL(String(text[match]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!')]}"))) else {
            throw LinkError.invalid
        }
        return try secure(url)
    }

    private static func pastedURL(_ text: String) -> URL? {
        // Foundation can escape an existing %20 a second time when the pasted
        // path also contains literal Unicode. Encode Unicode before URL parsing.
        guard text.utf8.contains(where: { $0 >= 128 }), text.contains("%") else { return URL(string: text) }
        var allowed = CharacterSet.urlFragmentAllowed
        allowed.insert(charactersIn: "%#[]")
        return text.addingPercentEncoding(withAllowedCharacters: allowed).flatMap { URL(string: $0) }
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

    /// A thumbnail is valid for the gallery, never a substitute for the selected
    /// file. These paths lack a reliable mapping back to the original asset.
    static func isPreviewOnly(_ url: URL) -> Bool {
        if matches(url, "pinimg.com"), let size = url.pathComponents.dropFirst().first,
           ["236x", "474x", "736x"].contains(size) {
            return true
        }
        switch url.host?.lowercased() {
        case "cdn.bsky.app":
            return url.path.hasPrefix("/img/feed_thumbnail/")
        case "thumb.wikimedia.org":
            return true
        case "upload.wikimedia.org":
            return url.path.hasPrefix("/wikipedia/commons/thumb/")
        case "files.mastodon.social":
            return url.path.hasPrefix("/media_attachments/files/") &&
                ["small", "preview"].contains(url.deletingLastPathComponent().lastPathComponent)
        default:
            return false
        }
    }

    /// Accept only public post identifiers. The query, handle, and any share token
    /// stay on the device, including for a pasted FxTwitter API link.
    static func xPostID(_ url: URL) -> String? {
        guard matches(url, "x.com", "twitter.com", "fxtwitter.com", "fixupx.com", "vxtwitter.com") else { return nil }
        let parts = url.pathComponents
        guard let index = parts.firstIndex(where: { ["status", "statuses"].contains($0.lowercased()) }),
              parts.indices.contains(index + 1) else { return nil }
        let id = parts[index + 1]
        guard id.utf8.count <= 20, numericID(id) else { return nil }
        if url.host?.lowercased() == "api.fxtwitter.com" {
            guard url.path == "/2/status/" + id || url.path == "/status/" + id else { return nil }
        }
        return id
    }

    static func requestURL(for url: URL) -> URL {
        let parts = url.pathComponents
        if let id = xPostID(url) {
            let legacy = url.host?.lowercased() == "api.fxtwitter.com" && url.path.hasPrefix("/status/")
            let path = legacy ? "/status/" : "/2/status/"
            if let api = URL(string: "https://api.fxtwitter.com" + path + id) { return api }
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
    static func isResizedPhoto(_ url: URL) -> Bool {
        guard url.host?.lowercased() == "pbs.twimg.com", url.path.hasPrefix("/media/"),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        if let colon = parts.path.lastIndex(of: ":"),
           isResized(String(parts.path[parts.path.index(after: colon)...])) {
            return true
        }
        return parts.queryItems?.contains {
            $0.name.lowercased() == "name" && isResized($0.value ?? "")
        } == true
    }

    private static func isResized(_ value: String) -> Bool {
        let size = value.lowercased()
        return ["thumb", "small", "medium", "large"].contains(size)
            || size.range(of: #"^[0-9]{1,5}x[0-9]{1,5}$"#, options: .regularExpression) != nil
    }

    static func assetPath(_ url: URL) -> String {
        let path = url.path
        guard path.hasPrefix("/media/"), let colon = path.lastIndex(of: ":") else { return path }
        let size = String(path[path.index(after: colon)...]).lowercased()
        guard size == "orig" || isResized(size) else { return path }
        return String(path[..<colon])
    }

    // Ask X's public image CDN for the uploaded size instead of the feed thumbnail.
    static func photo(_ url: URL, size: String) -> URL? {
        guard url.host?.lowercased() == "pbs.twimg.com", url.path.hasPrefix("/media/"),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var query = parts.queryItems ?? []
        query.removeAll { $0.name.lowercased() == "name" }
        let path = assetPath(url)
        if parts.path != path { parts.path = path }
        query.append(URLQueryItem(name: "name", value: size))
        parts.queryItems = query
        return parts.url
    }
}
