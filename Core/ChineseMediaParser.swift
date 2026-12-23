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
        if let video = note["video"] as? Object, let url = stream(video) {
            return [MediaLink(url: url, kind: .video, referer: page)]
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
        for field in [post?["images"], post?["image_list"], item["images"], item["image_list"], item["image_infos"]] {
            let photos = album(field, page)
            if !photos.isEmpty { return photos }
        }
        guard let video = item["video"] as? Object, let url = playback(video) else { return [] }
        return [MediaLink(url: url, kind: .video, referer: page)]
    }

    private static func album(_ value: Any?, _ page: URL) -> [MediaLink] {
        var results: [MediaLink] = []
        for image in (value as? [Any] ?? []).prefix(100) {
            let photo = image as? Object ?? [:]
            let info = photo["infoList"] as? [Object] ?? []
            let preferred = info.first { $0["imageScene"] as? String == "WB_DFT" }
            let main = address(photo["urlDefault"]) ?? address(image)
            let fallback = address(photo["display_image"]) ?? address(photo["image_url"]) ?? address(photo["urlPre"])
            if let url = main ?? fallback ?? address(preferred) ?? info.compactMap(address).last {
                results.append(MediaLink(url: url, kind: .image, referer: page))
            }
            // Some photo posts expose a separate, playable motion clip for each still.
            let video = photo["video"] as? Object ?? [:]
            if let clip = stream(photo) ?? playback(video) ?? address(photo["video_play_addr"]) {
                results.append(MediaLink(url: clip, kind: .video, referer: page))
            }
        }
        return results
    }

    private static func stream(_ object: Object) -> URL? {
        let media = object["media"] as? Object ?? object
        guard let streams = media["stream"] as? Object else { return nil }
        for codec in ["h264", "h265", "av1"] {
            let variants = streams[codec] as? [Object] ?? []
            if let url = best(variants, url: { address($0["masterUrl"] ?? $0["master_url"]) ?? address($0["backupUrls"]) }) {
                return url
            }
        }
        return nil
    }

    private static func playback(_ video: Object) -> URL? {
        let variants = (video["bit_rate"] ?? video["bitRate"]) as? [Object] ?? []
        let url = best(variants) { address($0["play_addr"] ?? $0["playAddr"]) }
        return url ?? address(video["play_addr"]) ?? address(video["playAddr"]) ?? address(video["download_addr"])
    }

    private static func best(_ variants: [Object], url: (Object) -> URL?) -> URL? {
        var highest: (URL, Int)?
        for variant in variants {
            let bitrate = variant["videoBitrate"] ?? variant["avgBitrate"] ?? variant["bit_rate"] ?? variant["bitRate"]
            let rate = bitrate as? Int ?? 0
            if rate > (highest?.1 ?? -1), let link = url(variant) { highest = (link, rate) }
        }
        return highest?.0
    }

    private static func address(_ value: Any?) -> URL? {
        let object = value as? Object
        let candidate = object?["url_list"] ?? object?["urlList"] ?? object?["url"] ?? value
        let addresses = candidate as? [String] ?? [candidate as? String ?? ""]
        for var raw in addresses where !raw.isEmpty {
            if raw.hasPrefix("//") { raw = "https:" + raw }
            guard let link = URL(string: raw), let url = try? ShareURL.secure(link),
                  !["m3u8", "mpd", "m4s", "ts"].contains(url.pathExtension.lowercased()) else { continue }
            return url
        }
        return nil
    }
}
