import Foundation

/// Parses playlists only. The caller must apply URL validation to redirects and
/// download the initialization segment once, then each segment in playlist order.
enum HLSPlaylist: Equatable, Sendable {
    case master(URL)
    case media(initialization: URL?, segments: [URL], duration: Double)

    enum Issue: Error, LocalizedError {
        case invalid, protectedContent, live, separateAudio, byteRange, discontinuous, tooMany, missingMap

        var errorDescription: String? {
            switch self {
            case .invalid: return "HLS 清单不完整或没有可下载的视频。"
            case .protectedContent: return "不支持加密或受 DRM 保护的 HLS 视频。"
            case .live: return "仅支持已有结束标记的 HLS 点播视频，暂不支持直播。"
            case .separateAudio: return "此 HLS 视频的音频与画面分开提供，暂不支持合并。"
            case .byteRange: return "暂不支持按字节范围读取的 HLS 分片。"
            case .discontinuous: return "HLS 分片不连续或初始化段发生变化，无法安全拼接。"
            case .tooMany: return "HLS 视频最多支持 3000 个分片。"
            case .missingMap: return "HLS 视频缺少分片所需的初始化段。"
            }
        }
    }

    private typealias Attributes = [String: String]
    private typealias Variant = (url: URL, info: Attributes)

    static func parse(_ data: Data, pageURL: URL) throws -> HLSPlaylist {
        let base = try ShareURL.secure(pageURL)
        guard data.count <= 6 * 1024 * 1024 else { throw LinkError.oversized }
        guard var text = String(data: data, encoding: .utf8) else { throw Issue.invalid }
        if text.first == "\u{feff}" { text.removeFirst() }
        // Bound preprocessing as well as the number of media entries. A small
        // response can otherwise expand into millions of one-character lines.
        let lines = text.split(maxSplits: 65_536, whereSeparator: \.isNewline)
        guard lines.count <= 65_536 else { throw LinkError.oversized }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "#EXTM3U" else { throw Issue.invalid }

        func resolve(_ value: String?) throws -> URL {
            guard let value, !value.isEmpty, !value.contains("{$"),
                  let url = URL(string: value, relativeTo: base)?.absoluteURL else { throw Issue.invalid }
            return try ShareURL.secure(url)
        }

        var variants: [Variant] = []
        var muxedGroups = Set<String>()
        var nextVariant: Attributes?
        var initialization: URL?
        var segments: [URL] = []
        var duration: Double = 0
        var nextSegment = false
        var ended = false
        for raw in lines.dropFirst() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if !line.hasPrefix("#") {
                let url = try resolve(line)
                if let info = nextVariant {
                    guard variants.count < 3000 else { throw LinkError.oversized }
                    variants.append((url, info))
                    nextVariant = nil
                } else {
                    guard nextSegment, !ended else { throw Issue.invalid }
                    guard segments.count < 3000 else { throw Issue.tooMany }
                    if initialization == nil && ["m4s", "cmfv", "cmfa"].contains(url.pathExtension.lowercased()) {
                        throw Issue.missingMap
                    }
                    segments.append(url)
                    nextSegment = false
                }
                continue
            }

            let fields = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let tag = fields[0].trimmingCharacters(in: .whitespaces).uppercased()
            let payload = fields.count == 2 ? fields[1] : ""
            switch tag {
            case "#EXT-X-KEY", "#EXT-X-SESSION-KEY":
                guard let key = try? attributes(payload), key == ["METHOD": "NONE"] else { throw Issue.protectedContent }
            case "#EXT-X-FAXS-CM", "#EXT-X-DRM":
                throw Issue.protectedContent
            case "#EXT-X-BYTERANGE":
                throw Issue.byteRange
            case "#EXT-X-DISCONTINUITY", "#EXT-X-GAP", "#EXT-X-SKIP":
                throw Issue.discontinuous
            case "#EXT-X-I-FRAMES-ONLY":
                throw Issue.invalid
            case "#EXT-X-MEDIA":
                let info = try attributes(payload)
                if let uri = info["URI"] {
                    _ = try resolve(uri)
                } else if info["TYPE"] == "AUDIO", let group = info["GROUP-ID"] {
                    // With no URI the audio rendition is carried in the video stream.
                    muxedGroups.insert(group)
                }
            case "#EXT-X-STREAM-INF":
                guard nextVariant == nil, segments.isEmpty, !nextSegment, initialization == nil, !ended else {
                    throw Issue.invalid
                }
                nextVariant = try attributes(payload)
            case "#EXT-X-MAP":
                guard variants.isEmpty, nextVariant == nil, !ended else { throw Issue.invalid }
                let info = try attributes(payload)
                guard info["BYTERANGE"] == nil else { throw Issue.byteRange }
                let map = try resolve(info["URI"])
                if !segments.isEmpty && initialization != map { throw Issue.discontinuous }
                initialization = map
            case "#EXTINF":
                let length = payload.prefix(while: { $0 != "," }).trimmingCharacters(in: .whitespaces)
                guard let seconds = Double(length), seconds.isFinite, seconds > 0,
                      !nextSegment, variants.isEmpty, nextVariant == nil, !ended else { throw Issue.invalid }
                duration += seconds
                guard duration.isFinite else { throw Issue.invalid }
                nextSegment = true
            case "#EXT-X-ENDLIST":
                guard !nextSegment, nextVariant == nil, variants.isEmpty, !ended else { throw Issue.invalid }
                ended = true
            default:
                break
            }
        }
        guard nextVariant == nil, !nextSegment else { throw Issue.invalid }
        if !variants.isEmpty { return .master(try preferred(variants, muxedGroups: muxedGroups)) }
        guard ended else { throw Issue.live }
        guard !segments.isEmpty else { throw Issue.invalid }
        return .media(initialization: initialization, segments: segments, duration: duration)
    }

    /// Quoted CODECS, names and signed URI values can contain commas and equals signs.
    private static func attributes(_ source: Substring) throws -> Attributes {
        var quoted = false
        var result: Attributes = [:]
        let fields = source.split(maxSplits: 128, omittingEmptySubsequences: false) { character in
            if character == "\"" { quoted.toggle() }
            return !quoted && character == ","
        }
        guard !quoted, fields.count <= 128 else { throw Issue.invalid }
        for field in fields {
            guard let equal = field.firstIndex(of: "=") else { throw Issue.invalid }
            let key = field[..<equal].trimmingCharacters(in: .whitespaces).uppercased()
            var value = field[field.index(after: equal)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2 && value.first == "\"" && value.last == "\"" {
                value = String(value.dropFirst().dropLast())
            }
            guard !key.isEmpty, !value.isEmpty, !value.contains("\""), result[key] == nil else { throw Issue.invalid }
            result[key] = value
        }
        return result
    }

    private static func preferred(_ variants: [Variant], muxedGroups: Set<String>) throws -> URL {
        let audio = ["mp4a", "ac-3", "ec-3", "ac-4", "opus", "flac", "alac", "aac"]
        var separate = false
        var best: (url: URL, rank: (Int, Double, UInt64))?
        for (url, info) in variants {
            if let group = info["AUDIO"], !muxedGroups.contains(group) {
                separate = true
                continue
            }
            let codecs = (info["CODECS"] ?? "").lowercased().split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces).prefix(while: { $0 != "." })
            }
            let hasAudio = codecs.contains { audio.contains(String($0)) }
            if hasAudio && codecs.allSatisfy({ audio.contains(String($0)) }) { continue }
            // Prefer known in-band audio over an unspecified codec list or a silent variant.
            let sound = hasAudio || info["AUDIO"] != nil ? 2 : (codecs.isEmpty ? 1 : 0)
            let size = (info["RESOLUTION"] ?? "").lowercased().split(separator: "x").compactMap { UInt32($0) }
            let area = size.count == 2 ? Double(size[0]) * Double(size[1]) : 0
            let rate = UInt64(info["BANDWIDTH"] ?? info["AVERAGE-BANDWIDTH"] ?? "") ?? 0
            let rank = (sound, area, rate)
            if let best, best.rank >= rank { continue }
            best = (url, rank)
        }
        guard let best, !separate || best.rank.0 > 0 else { throw separate ? Issue.separateAudio : Issue.invalid }
        return best.url
    }
}
