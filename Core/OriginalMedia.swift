import Foundation

extension ChineseMediaParser {
    /// Choose public source assets, never a platform's marked sharing/export rendition.
    /// Leave unrelated sites alone: a user's own filename can legitimately contain "watermark".
    static func originalLinks(for url: URL, kind: MediaKind) -> [URL] {
        guard let url = try? ShareURL.secure(url) else { return [] }
        if kind == .video, ShareURL.matches(url, "snssdk.com", "iesdouyin.com", "douyin.com", "amemv.com"),
           url.pathComponents.contains("playwm") {
            guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [] }
            // Change only the endpoint. Query parameters, escaping and the video ID are opaque.
            parts.percentEncodedPath = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
                .map { $0 == "playwm" ? "play" : String($0) }.joined(separator: "/")
            guard let clean = parts.url, !isWatermarked(clean) else { return [] }
            return [clean]
        }
        if kind == .image, isRedPreview(url) {
            // Current web URLs contain a time bucket and a per-request prefix before the image key.
            // The key can have more than one component, e.g. spectrum or notes_pre_post/spectrum.
            var path = url.path.split(separator: "/")
            if path.count >= 3, path[0].count >= 8, path[0].allSatisfy(\.isNumber) {
                path.removeFirst(2)
            }
            let key = path.joined(separator: "/").prefix { $0 != "!" }
            return redImageSources(String(key))
        }
        return isWatermarked(url) ? [] : [url]
    }

    static func isWatermarked(_ url: URL) -> Bool {
        guard ShareURL.matches(url, "douyin.com", "iesdouyin.com", "amemv.com", "snssdk.com",
                               "douyinpic.com", "douyinvod.com", "byteimg.com", "pstatp.com",
                               "xiaohongshu.com", "rednote.com", "rednotecdn.com", "xhscdn.com",
                               "kwimgs.com", "yximgs.com", "ks-cdn.com", "kwaicdn.com", "gifshow.com")
        else { return false }
        let path = url.path.lowercased()
        // The web-preview hosts also serve URLs without a transformation suffix.
        // They may populate the grid, but must never be an export destination.
        if isRedPreview(url) { return true }
        if path.split(separator: "/").contains(where: { ["playwm", "downloadwm", "watermark"].contains($0) }) {
            return true
        }
        if let marker = path.range(of: "~tplv-dy-"), path[marker.lowerBound...].contains("-water") {
            return true
        }
        let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return parameters.contains { item in
            let key = item.name.lowercased()
            let value = item.value?.lowercased() ?? ""
            if key == "x-oss-process" { return value.contains("watermark") }
            return ["watermark", "water_mark", "with_watermark", "wm"].contains(key)
                && !["0", "false", "no", "none", ""].contains(value)
        }
    }

    static func isRedPreview(_ url: URL) -> Bool {
        guard ShareURL.matches(url, "xhscdn.com", "rednotecdn.com", "xiaohongshu.com", "rednote.com"),
              let host = url.host?.lowercased() else { return false }
        return host.hasPrefix("sns-web") || host.hasPrefix("sns-img") && url.path.contains("!")
    }

    static func redImageSources(_ input: String?) -> [URL] {
        guard let key = assetKey(input) else { return [] }
        return [
            "https://sns-img-bd.xhscdn.com/\(key)",
            "https://sns-img-qc.xhscdn.com/\(key)",
            "https://ci.xiaohongshu.com/\(key)?imageView2/format/jpg"
        ].compactMap { URL(string: $0) }
    }

    static func redVideoSources(_ input: String?) -> [URL] {
        guard let key = assetKey(input) else { return [] }
        return ["https://sns-video-bd.xhscdn.com/\(key)", "https://sns-video-qc.xhscdn.com/\(key)"]
            .compactMap { URL(string: $0) }
    }

    private static func assetKey(_ input: String?) -> String? {
        guard let input, !input.isEmpty, input.utf8.count <= 512 else { return nil }
        let key = input.hasPrefix("/") ? String(input.dropFirst()) : input
        let components = key.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count <= 6, components.allSatisfy({
            !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
            }
        }) else { return nil }
        return key
    }
}
