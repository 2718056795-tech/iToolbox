import Foundation

struct NoteCue: Hashable, Sendable {
    let start: TimeInterval
    let end: TimeInterval?
    let text: String

    init(start: TimeInterval, end: TimeInterval? = nil, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

enum TimelineNotes {
    static let byteLimit = 4 * 1024 * 1024
    static let cueLimit = 20_000
    static let maxTime: TimeInterval = 864_000
    static let lineLimit = 160_000

    private enum Failure: LocalizedError {
        case size, count, lines, encoding, empty, timing, source

        var errorDescription: String? {
            switch self {
            case .size: return "字幕文件或文字不能超过 4 MiB。"
            case .count: return "一次最多处理 2 万条字幕。"
            case .lines: return "字幕文件最多可包含 16 万行。"
            case .encoding: return "无法读取字幕，请使用 UTF-8 或带字节序标记的 UTF-16 文件。"
            case .empty: return "未找到有效字幕，请检查 SRT 或 WebVTT 文件是否包含时间轴和文字。"
            case .timing: return "字幕时间无效，请检查起止顺序、分秒和毫秒。"
            case .source: return "原视频仅支持哔哩哔哩或 YouTube 的 HTTPS 公开视频链接，也可以留空。"
            }
        }
    }

    private struct Caption {
        let start: TimeInterval
        let end: TimeInterval
        var lines: [String] = []
    }

    static func parse(_ data: Data) throws -> [NoteCue] {
        guard data.count <= byteLimit else { throw Failure.size }
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard var text = String(data: data, encoding: utf16 ? .utf16 : .utf8),
              !text.utf8.contains(0) else { throw Failure.encoding }
        if text.first == "\u{FEFF}" { text.removeFirst() }

        // Bound the number of substrings even for a file made up of blank lines.
        let lines = text.split(maxSplits: lineLimit, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count <= lineLimit else { throw Failure.lines }
        var captions: [Caption] = []
        var active = false
        var skipping = false
        for raw in lines {
            try Task.checkCancellation()
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                active = false
                skipping = false
                continue
            }
            if skipping { continue }
            if !active, line == "STYLE" || line == "REGION" || line == "NOTE" ||
                line.hasPrefix("NOTE ") || line.hasPrefix("NOTE\t") {
                skipping = true
                continue
            }
            if line.first?.isNumber == true, let arrow = line.range(of: "-->"), line[..<arrow.lowerBound].contains(":") {
                guard captions.count < cueLimit else { throw Failure.count }
                let left = line[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
                let right = line[arrow.upperBound...].split(maxSplits: 1, whereSeparator: \.isWhitespace)
                guard let end = right.first, let from = seconds(left), let to = seconds(String(end)),
                      from < to else { throw Failure.timing }
                captions.append(Caption(start: from, end: to))
                active = true
            } else if active {
                let value = clean(line)
                if !value.isEmpty { captions[captions.count - 1].lines.append(value) }
            }
        }

        // Keep every original interval, including rolling captions. De-duplicate
        // the reading copy only, so exporting SRT never loses a timed line.
        let cues = captions.sorted(by: { $0.start < $1.start }).compactMap { caption -> NoteCue? in
            guard !caption.lines.isEmpty else { return nil }
            return NoteCue(start: caption.start, end: caption.end, text: caption.lines.joined(separator: "\n"))
        }
        guard !cues.isEmpty else { throw Failure.empty }
        return cues
    }

    private static func seconds(_ value: String) -> TimeInterval? {
        guard value.utf8.count <= 14 else { return nil }
        let fields = value.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard fields.count == 2, fields[1].count == 3 else { return nil }
        let clock = fields[0].split(separator: ":", omittingEmptySubsequences: false)
        guard clock.count == 2 || clock.count == 3,
              clock.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              fields[1].utf8.allSatisfy({ (48...57).contains($0) }),
              let hours = Int(clock.count == 3 ? clock[0] : "0"),
              let m = clock.suffix(2).first, m.count == 2, let minutes = Int(m), minutes < 60,
              let s = clock.last, s.count == 2, let seconds = Int(s), seconds < 60,
              let milliseconds = Int(fields[1]) else { return nil }
        let time = Double(hours * 3600 + minutes * 60 + seconds) + Double(milliseconds) / 1000
        return time <= maxTime ? time : nil
    }

    private static func clean(_ line: String) -> String {
        let tags = #"(?i)</?(?:b|i|u|c|v|lang|ruby|rt|font)(?:[.\s][^<>]*)?>|<[0-9:]+[.,][0-9]{3}>|\{\\[^{}]*\}"#
        var text = line.replacingOccurrences(of: tags, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        if text.contains("&") {
            for (entity, literal) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                                      ("&apos;", "'"), ("&#39;", "'"), ("&amp;", "&")] {
                text = text.replacingOccurrences(of: entity, with: literal)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func singleLine(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func validate(_ url: URL) throws {
        _ = try Video(url)
    }

    static func subtitleTitle(_ title: String, partial: Bool) -> String {
        // File names are shortened at the end. Keep the warning at the front.
        partial ? "部分字幕_" + title : title
    }

    static func markdown(_ cues: [NoteCue], title: String, source: URL?,
                         deduplicateRolling: Bool = true) throws -> String {
        guard cues.count <= cueLimit else { throw Failure.count }
        guard title.utf8.count <= byteLimit else { throw Failure.size }
        var remaining = byteLimit
        for cue in cues {
            guard (0...maxTime).contains(cue.start) else { throw Failure.timing }
            if let end = cue.end, !(end > cue.start && end <= maxTime) { throw Failure.timing }
            guard cue.text.utf8.count <= remaining else { throw Failure.size }
            remaining -= cue.text.utf8.count
        }
        let video = try source.map(Video.init)
        let heading = singleLine(title)
        var output = "# " + (heading.isEmpty ? "视频笔记" : escape(heading)) + "\n\n"
        if let video { output += "[原视频](\(video.base))\n\n" }
        output += "## 时间轴\n"
        var minute: Int?
        var seen: Set<NoteCue> = []
        var ends: [String: TimeInterval] = [:]
        for cue in cues.sorted(by: { $0.start < $1.start }) {
            try Task.checkCancellation()
            let text: String
            if deduplicateRolling, let end = cue.end {
                // Retain simultaneous speakers and later repetitions while
                // suppressing text that a rolling caption keeps on screen.
                text = cue.text.split(whereSeparator: \.isNewline).compactMap { raw -> String? in
                    let line = singleLine(String(raw))
                    let last = ends[line] ?? -1
                    ends[line] = max(last, end)
                    return !line.isEmpty && cue.start > last ? line : nil
                }.joined(separator: " ")
            } else {
                text = singleLine(cue.text)
            }
            guard !text.isEmpty,
                  !deduplicateRolling || seen.insert(NoteCue(start: cue.start, text: text)).inserted else { continue }
            let second = Int(cue.start)
            if minute != second / 60 {
                minute = second / 60
                output += "\n### \(timestamp(second / 60 * 60))\n\n"
            }
            let time = timestamp(second)
            let label = video.map { "[\(time)](\($0.link(at: second)))" } ?? "**\(time)**"
            output += "- \(label) \(escape(text))\n"
        }
        guard minute != nil else { throw Failure.empty }
        return output
    }

    private static func timestamp(_ time: Int) -> String {
        let prefix = time >= 3600 ? String(format: "%02d:", time / 3600) : ""
        return prefix + String(format: "%02d:%02d", time / 60 % 60, time % 60)
    }

    // Treat imported captions and user-supplied titles as literal Markdown text.
    private static func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            if "\\[]*_<>\u{60}~|".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// Rebuild links from known public video identifiers. Never copy arbitrary
    /// paths, credentials, tracking parameters or fragments into the note.
    private struct Video {
        let base: String
        let youtube: Bool

        init(_ url: URL) throws {
            guard url.absoluteString.utf8.count <= 8192,
                  let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
                  parts.port == nil || parts.port == 443, let host = parts.host?.lowercased()
            else { throw Failure.source }
            let path = parts.percentEncodedPath.split(separator: "/").map(String.init)
            let query = parts.queryItems ?? []
            switch host {
            case "bilibili.com", "www.bilibili.com", "m.bilibili.com":
                guard path.count == 2, path[0] == "video",
                      path[1].range(of: #"^(BV[A-Za-z0-9]{10}|av[0-9]{1,18})\z"#, options: .regularExpression) != nil
                else { throw Failure.source }
                var page = "https://www.bilibili.com/video/" + path[1]
                if let p = query.first(where: { $0.name == "p" }) {
                    guard let part = p.value.flatMap(Int.init), (1...10_000).contains(part) else { throw Failure.source }
                    page += "?p=\(part)"
                }
                base = page
                youtube = false
            case "b23.tv":
                guard path.count == 1, path[0].range(of: #"^[a-zA-Z0-9]{5,20}\z"#, options: .regularExpression) != nil
                else { throw Failure.source }
                base = "https://b23.tv/" + path[0]
                youtube = false
            case "youtu.be", "youtube.com", "www.youtube.com", "m.youtube.com":
                let id: String?
                if host == "youtu.be" {
                    id = path.count == 1 ? path[0] : nil
                } else if path == ["watch"] {
                    id = query.first(where: { $0.name == "v" })?.value
                } else if path.count == 2, ["shorts", "embed", "live"].contains(path[0]) {
                    id = path[1]
                } else { throw Failure.source }
                guard let id, id.range(of: #"^[a-zA-Z0-9_-]{11}\z"#, options: .regularExpression) != nil
                else { throw Failure.source }
                base = "https://www.youtube.com/watch?v=" + id
                youtube = true
            default: throw Failure.source
            }
        }

        func link(at seconds: Int) -> String {
            base + (base.contains("?") ? "&" : "?") + "t=\(seconds)" + (youtube ? "s" : "")
        }
    }
}
