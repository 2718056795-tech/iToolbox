import Foundation
import CoreFoundation

/// Public Bilibili captions only. Do not send credentials or retain signed subtitle URLs.
enum VideoCaptions {
    struct Transcript {
        let title: String
        let source: URL
        let cues: [NoteCue]
    }

    enum Failure: LocalizedError {
        case link, unavailable, language, timing
        var errorDescription: String? {
            switch self {
            case .link: return "请使用哔哩哔哩视频页的 BV、av 或 b23.tv 分享链接。"
            case .unavailable: return "暂时读不到公开字幕。部分视频需要登录或没有字幕，可以改用字幕文件或本机音视频。"
            case .language: return "没有可读的字幕内容，请换一份字幕文件。"
            case .timing: return "公开字幕中的时间戳无效，请换一份字幕文件。"
            }
        }
    }

    private typealias Object = [String: Any]
    private static let referer = URL(string: "https://www.bilibili.com/")
    private static func json(_ url: URL, fetch: MediaResolver.Fetch) async throws -> Object {
        var next = try ShareURL.secure(url)
        for _ in 0..<4 {
            try Task.checkCancellation()
            guard ShareURL.matches(next, "bilibili.com", "hdslb.com", "bilivideo.com", "biliapi.net") else {
                throw Failure.unavailable
            }
            switch try await fetch(next, referer, nil) {
            case .redirect(let to): next = try ShareURL.secure(to)
            case .page(let bytes):
                guard bytes.count <= 4_000_000,
                      let value = try? JSONSerialization.jsonObject(with: bytes) as? Object else {
                    throw Failure.unavailable
                }
                return value
            default: throw Failure.unavailable
            }
        }
        throw Failure.unavailable
    }

    static func read(_ url: URL, language: String, fetch: MediaResolver.Fetch = MediaTransfer.get) async throws -> Transcript {
        var page = try ShareURL.secure(url)
        if ShareURL.matches(page, "b23.tv") {
            guard case .redirect(let target) = try await fetch(page, nil, nil) else { throw Failure.link }
            page = try ShareURL.secure(target)
        }
        let path = page.pathComponents
        guard ShareURL.matches(page, "bilibili.com"),
              let video = path.firstIndex(of: "video"), path.indices.contains(video + 1) else { throw Failure.link }
        let id = path[video + 1]
        let query: String
        if id.range(of: #"^BV[0-9A-Za-z]{10}$"#, options: .regularExpression) != nil {
            query = "bvid=" + id
        } else if id.range(of: #"^av[0-9]{1,18}$"#, options: .regularExpression) != nil {
            query = "aid=" + String(id.dropFirst(2))
        } else { throw Failure.link }
        let p = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "p" }?.value ?? "1"
        guard let part = Int(p), (1...10_000).contains(part),
              let canonical = URL(string: "https://www.bilibili.com/video/" + id + (part == 1 ? "" : "?p=\(part)")),
              let view = URL(string: "https://api.bilibili.com/x/web-interface/view?" + query) else { throw Failure.link }
        let info = try await json(view, fetch: fetch)
        guard let data = info["data"] as? Object, let parts = data["pages"] as? [Object],
              parts.indices.contains(part - 1), let cid = parts[part - 1]["cid"] as? Int, cid > 0,
              let address = URL(string: "https://api.bilibili.com/x/player/v2?\(query)&cid=\(cid)") else {
            throw Failure.unavailable
        }
        let response = try await json(address, fetch: fetch)
        guard let player = response["data"] as? Object,
              let subtitles = player["subtitle"] as? Object,
              let tracks = subtitles["subtitles"] as? [Object], !tracks.isEmpty else { throw Failure.unavailable }
        let lang = String(language.prefix(2)).lowercased()
        let preferred = tracks.first { ($0["lan"] as? String)?.lowercased().contains(lang) == true }
        guard var location = (preferred ?? tracks[0])["subtitle_url"] as? String else { throw Failure.unavailable }
        if location.hasPrefix("//") { location = "https:" + location }
        guard let subtitle = URL(string: location) else { throw Failure.unavailable }
        let captions = try await json(subtitle, fetch: fetch)
        guard let body = captions["body"] as? [Object], body.count <= TimelineNotes.cueLimit else { throw Failure.language }
        func timestamp(_ raw: Any?) throws -> Double {
            // JSON booleans also bridge to NSNumber, but are not timestamps.
            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  (0...TimelineNotes.maxTime).contains(value.doubleValue) else { throw Failure.timing }
            return value.doubleValue
        }
        let cues = try body.compactMap { row -> NoteCue? in
            try Task.checkCancellation()
            guard let content = (row["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !content.isEmpty else { return nil }
            let start = try timestamp(row["from"])
            guard start < TimelineNotes.maxTime else { throw Failure.timing }
            var end: Double?
            if let raw = row["to"], !(raw is NSNull) {
                let time = try timestamp(raw)
                guard time > start else { throw Failure.timing }
                end = time
            }
            return NoteCue(start: start, end: end, text: content)
        }
        guard !cues.isEmpty else { throw Failure.language }
        var title = data["title"] as? String ?? "视频笔记"
        if parts.count > 1, let name = parts[part - 1]["part"] as? String { title += " · " + name }
        return Transcript(title: title, source: canonical, cues: cues)
    }
}
