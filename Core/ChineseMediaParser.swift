import Foundation

/// Read a public share page's own data without executing scripts or following recommendations.
enum ChineseMediaParser {
    private typealias Object = [String: Any]

    static func parse(_ html: String, pageURL: URL) -> [MediaLink] {
        let red = ShareURL.isRed(pageURL)
        guard red || ShareURL.isDouyin(pageURL) else { return [] }

        func links(from state: Object) -> [MediaLink] {
            let media = red ? redNote(state, pageURL) : douyin(state, pageURL)
            var seen = Set<URL>()
            return media.filter { seen.insert($0.url).inserted }
        }

        let body = html.drop(while: { $0.isWhitespace })
        if body.first == "{", let state = object(body) { return links(from: state) }

        // Some desktop pages percent-encode the entire state in a RENDER_DATA script.
        let marker = #"(?:\b(?:__INITIAL_STATE__|_ROUTER_DATA)\s*=\s*(?=\{)|<script\b[^>]*\bid\s*=\s*['"]RENDER_DATA['"][^>]*>\s*)"#
        var remainder = html[...]
        for _ in 0..<8 {
            guard let match = remainder.range(of: marker, options: [.regularExpression, .caseInsensitive]) else { break }
            remainder = remainder[match.upperBound...]
            let end = remainder.range(of: "</script", options: .caseInsensitive)?.lowerBound ?? remainder.endIndex
            let script = remainder[..<end]
            let decoded = script.first == "%" ? script.removingPercentEncoding : nil
            guard let state = object(decoded.map { $0[...] } ?? script) else { continue }
            let media = links(from: state)
            if !media.isEmpty { return media }
        }
        return []
    }

    /// Extract one object, respecting quoted braces, backslashes and literal "undefined" in URLs.
    /// The page can contain a few JS-only placeholders outside JSON strings.
    private static func object(_ text: Substring) -> Object? {
        guard text.first == "{" else { return nil }
        if let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object { return parsed }
        var rest = text.utf8[...]
        var data = Data()
        var depth = 0, quoted = false
        while let byte = rest.first {
            if !quoted {
                if byte == 117, rest.starts(with: "undefined".utf8) {
                    data.append(contentsOf: "null".utf8)
                    rest = rest.dropFirst(9)
                    continue
                }
                if byte == 110, rest.starts(with: "new Map([])".utf8) || rest.starts(with: "new Set([])".utf8) {
                    data.append(contentsOf: "[]".utf8)
                    rest = rest.dropFirst(11)
                    continue
                }
                if byte == 123 { depth += 1 }
                if byte == 125 { depth -= 1 }
            }
            data.append(byte)
            rest = rest.dropFirst()
            if quoted && byte == 92 {
                guard let escaped = rest.first else { return nil }
                data.append(escaped)
                rest = rest.dropFirst()
            } else if byte == 34 {
                quoted.toggle()
            } else if depth == 0 {
                return (try? JSONSerialization.jsonObject(with: data)) as? Object
            }
        }
        return nil
    }

    private static func redNote(_ state: Object, _ page: URL) -> [MediaLink] {
        let details = state["note"] as? Object
        let mobile = state["noteData"] as? Object
        let phoneNote = (mobile?["data"] as? Object)?["noteData"] as? Object
        let map = details?["noteDetailMap"] as? Object
        let pathID = page.lastPathComponent
        let explicitID = pathID.count == 24 && pathID.allSatisfy(\.isHexDigit) ? pathID : nil
        let id = explicitID ?? details?["firstNoteId"] as? String ?? (map?.count == 1 ? map?.keys.first : nil)
        let entry = map?[pathID] as? Object ?? id.flatMap { map?[$0] as? Object }
        guard let note = phoneNote ?? mobile?["note"] as? Object ?? entry?["note"] as? Object
                ?? details?["note"] as? Object else { return [] }
        if let video = note["video"] as? Object {
            let photo = (note["imageList"] as? [Object])?.first
            let cover = preview(photo ?? [:]) ?? preview(note["cover"] as? Object ?? [:])
                ?? rawURLs(video["cover"]).first
            if let link = makeLink(stream(video), .video, page, previewURL: cover) { return [link] }
        }
        // A video note's imageList contains its cover, not a photo album.
        if note["type"] as? String == "video" { return [] }
        return album(note["imageList"] ?? note["image_list"], page)
    }

    private static func douyin(_ state: Object, _ page: URL) -> [MediaLink] {
        let pathID = page.lastPathComponent
        let target = !pathID.isEmpty && pathID.allSatisfy(\.isNumber) ? pathID : nil
        let routes = (state["loaderData"] as? Object)?.values.compactMap { $0 as? Object } ?? []
        let wrappers = state.values.compactMap { $0 as? Object }
        let sources = [state] + routes + wrappers
        var items: [Object] = []
        for source in sources {
            for key in ["videoInfoRes", "slidesInfoRes", "noteInfoRes"] {
                guard let info = source[key] as? Object else { continue }
                items += (info["item_list"] ?? info["itemList"]) as? [Object] ?? []
            }
            for key in ["aweme_detail", "awemeDetail", "itemStruct"] {
                if let detail = source[key] as? Object { items.append(detail) }
            }
            if let video = source["videoDetail"] as? Object {
                items.append(video["detail"] as? Object ?? video)
            }
        }

        func itemID(_ item: Object) -> String? {
            let value = item["aweme_id"] ?? item["awemeId"] ?? item["id"]
            return value as? String ?? (value as? NSNumber)?.stringValue
        }
        let matching = items.first { target == nil || itemID($0) == target }
        guard let item = matching ?? items.first(where: { itemID($0) == nil }) else { return [] }
        let post = (item["image_post_info"] ?? item["imagePostInfo"]) as? Object
        var hasAlbum = false
        for field in [post?["images"], post?["image_list"], item["images"], item["image_list"], item["image_infos"]] {
            guard let images = field as? [Any], !images.isEmpty else { continue }
            hasAlbum = true
            let photos = album(images, page)
            if !photos.isEmpty { return photos }
        }
        // A generated slideshow must not replace an unavailable photo set.
        if hasAlbum { return [] }
        guard let video = item["video"] as? Object else { return [] }
        let cover = rawURLs(video["cover"]).first ?? rawURLs(video["origin_cover"]).first
        guard let link = makeLink(playback(video), .video, page, previewURL: cover) else { return [] }
        return [link]
    }

    private static func makeLink(_ candidates: [URL], _ kind: MediaKind, _ page: URL, previewURL: URL?) -> MediaLink? {
        var seen = Set<URL>()
        let links = candidates.filter { seen.insert($0).inserted && !isWatermarked($0) }
        guard let first = links.first else { return nil }
        return MediaLink(url: first, kind: kind, referer: page, alternatives: Array(links.dropFirst().prefix(3)),
                         previewURL: previewURL)
    }

    // Web previews can contain platform branding. Keep this selection independent from the export list.
    private static func preview(_ photo: Object) -> URL? {
        let info = photo["infoList"] as? [Object] ?? []
        for scene in info.prefix(16) where ["H5_PRV", "WB_PRV"].contains(scene["imageScene"] as? String ?? "") {
            if let preview = rawURLs(scene).first { return preview }
        }
        for key in ["urlPre", "thumbnail", "display_image", "displayImage", "urlDefault", "url", "url_list", "image_url"] {
            if let preview = rawURLs(photo[key]).first { return preview }
        }
        return nil
    }

    private static func album(_ value: Any?, _ page: URL) -> [MediaLink] {
        var results: [MediaLink] = []
        let red = ShareURL.isRed(page)
        for image in (value as? [Any] ?? []).prefix(100) {
            let photo = image as? Object ?? [:]
            var sources: [URL] = []
            if red {
                sources += redImageSources(photo["fileId"] as? String)
                sources += addresses(photo["urlDefault"], .image)
                sources += addresses(image, .image)
                sources += redImageSources(photo["traceId"] as? String)
                let info = photo["infoList"] as? [Object] ?? []
                for item in info.prefix(16) where ["WB_DFT", "H5_DTL", "ORIGIN"].contains(item["imageScene"] as? String ?? "") {
                    sources += addresses(item, .image)
                }
            } else {
                for key in ["origin_image", "originImage", "original_image", "originalImage", "display_image", "displayImage"] {
                    sources += addresses(photo[key], .image)
                }
                let files = addresses(image, .image)
                // Share pages often offer the same frame in WebP and JPEG. The latter imports into Photos directly.
                sources += files.filter { $0.pathExtension.lowercased() != "webp" }
                sources += files.filter { $0.pathExtension.lowercased() == "webp" }
                sources += addresses(photo["image_url"], .image)
            }
            let thumbnail = preview(photo)
            if let link = makeLink(sources, .image, page, previewURL: thumbnail) { results.append(link) }
            // Motion clips have their own source. A marked export is never a still-photo fallback.
            let video = photo["video"] as? Object ?? [:]
            var clips = red ? stream(photo) + stream(video) : playback(video)
            clips += addresses(photo["video_play_addr"], .video)
            if let link = makeLink(clips, .video, page, previewURL: thumbnail ?? rawURLs(video["cover"]).first) {
                results.append(link)
            }
        }
        return results
    }

    private static func stream(_ object: Object) -> [URL] {
        let media = object["media"] as? Object ?? object
        let consumer = object["consumer"] as? Object
        var links = redVideoSources(consumer?["originVideoKey"] as? String ?? object["originVideoKey"] as? String)
        guard let streams = media["stream"] as? Object else { return links }
        for codec in ["h264", "h265", "av1"] {
            for variant in ranked(streams[codec]) {
                links += addresses(variant["masterUrl"] ?? variant["master_url"], .video)
                links += addresses(variant["backupUrls"] ?? variant["backup_urls"], .video)
            }
        }
        return links
    }

    private static func playback(_ video: Object) -> [URL] {
        var links: [URL] = []
        for variant in ranked(video["bit_rate"] ?? video["bitRate"]) {
            links += addresses(variant["play_addr"] ?? variant["playAddr"], .video)
        }
        // download_addr and owner_watermark_image are sharing exports, not playback sources.
        for key in ["play_addr", "playAddr", "play_addr_h264", "play_addr_265"] {
            links += addresses(video[key], .video)
        }
        return links
    }

    private static func ranked(_ values: Any?) -> [Object] {
        func bitrate(_ item: Object) -> Int {
            let value = item["videoBitrate"] ?? item["avgBitrate"] ?? item["bit_rate"] ?? item["bitRate"]
            return value as? Int ?? 0
        }
        return (values as? [Object] ?? []).prefix(32).sorted { bitrate($0) > bitrate($1) }
    }

    private static func addresses(_ value: Any?, _ kind: MediaKind) -> [URL] {
        rawURLs(value).flatMap { originalLinks(for: $0, kind: kind) }
    }

    private static func rawURLs(_ value: Any?) -> [URL] {
        let object = value as? Object
        let candidate = object?["url_list"] ?? object?["urlList"] ?? object?["url"] ?? value
        let addresses = candidate as? [String] ?? [candidate as? String ?? ""]
        var result: [URL] = []
        for var raw in addresses.prefix(8) where !raw.isEmpty {
            if raw.hasPrefix("//") { raw = "https:" + raw }
            guard let link = URL(string: raw),
                  !["m3u8", "mpd", "m4s", "ts"].contains(link.pathExtension.lowercased()) else { continue }
            if let url = try? ShareURL.secure(link) { result.append(url) }
        }
        return result
    }
}
