import Foundation

/// Public, explicitly declared media only. Never evaluate scripts, follow embeds or collect page decorations.
enum WebMediaParser {
    static func parse(_ html: String, pageURL: URL) -> [MediaLink] {
        var videos = [MediaLink](), images = [MediaLink]()
        var hasVideo = false, inVideo = false
        var seen = Set<MediaLink>()
        var base: URL?

        func resolve(_ raw: String?) -> URL? {
            guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, !value.hasPrefix("#"), value.utf8.count <= 16_384,
                  let url = URL(string: unescape(value), relativeTo: base ?? pageURL)?.absoluteURL else { return nil }
            return try? ShareURL.secure(url)
        }

        func add(_ raw: String?, as kind: MediaKind?) {
            if kind == .video { hasVideo = true }
            guard let url = resolve(raw), url != pageURL else { return }
            let ext = url.pathExtension.lowercased()
            let video = ["mp4", "mov", "m4v", "3gp", "3g2", "avi", "mkv", "webm"].contains(ext)
            let image = ["jpg", "jpeg", "png", "gif", "webp", "heic", "avif", "tif", "tiff", "bmp"].contains(ext)
            guard !["mpd", "m4s", "ts", "html", "htm", "swf", "svg"].contains(ext),
                  video || image || !url.pathComponents.contains(where: { ["embed", "player"].contains($0.lowercased()) })
            else { return }
            if ext == "m3u8", kind != .image {
                let link = MediaLink(url: url, kind: .hls, referer: pageURL)
                if videos.count < 100, seen.insert(link).inserted { videos.append(link) }
                return
            }
            let inferred: MediaKind? = video ? .video : image ? .image : nil
            guard let format = kind ?? inferred, inferred == nil || inferred == format else { return }
            let link = MediaLink(url: url, kind: format, referer: pageURL)
            guard (format == .video ? videos.count : images.count) < 100, seen.insert(link).inserted else { return }
            if format == .video { videos.append(link) } else { images.append(link) }
        }

        func readJSON(_ item: Any, depth: Int = 0) {
            guard depth < 16 else { return }
            if let array = item as? [Any] {
                for child in array { readJSON(child, depth: depth + 1) }
                return
            }
            guard let object = item as? [String: Any] else { return }
            let types = object["@type"] as? [String] ?? [object["@type"] as? String ?? ""]
            let names = types.compactMap { $0.lowercased().split(separator: "/").last }
            let type: MediaKind? = names.contains("videoobject") ? .video : names.contains("imageobject") ? .image : nil
            let content = object["contentUrl"] ?? object["contentURL"]
            add(content as? String, as: type)
            for url in content as? [String] ?? [] { add(url, as: type) }
            for key in ["@graph", "mainEntity", "associatedMedia", "video", "image", "itemListElement", "item"] {
                if let child = object[key] { readJSON(child, depth: depth + 1) }
            }
        }

        var cursor = Tags(text: html[...])
        while !Task.isCancelled, let (tag, attributes) = cursor.next() {
            switch tag {
            case "base" where base == nil: base = resolve(attributes["href"])
            case "meta":
                let content = attributes["content"]
                switch (attributes["property"] ?? attributes["name"])?.lowercased() {
                case "og:video", "og:video:url", "og:video:secure_url", "twitter:player:stream":
                    add(content, as: .video)
                case "og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src":
                    add(content, as: .image)
                case "twitter:player": hasVideo = true
                case "og:type" where content?.lowercased().hasPrefix("video") == true: hasVideo = true
                default: break
                }
            case "video":
                inVideo = true
                add(attributes["src"], as: .video)
            case "/video": inVideo = false
            case "source":
                let mime = attributes["type"]?.lowercased()
                if inVideo || mime?.hasPrefix("video/") == true || mime?.contains("mpegurl") == true { add(attributes["src"], as: .video) }
            case "script":
                let body = cursor.through("</script")
                if attributes["type"]?.lowercased().hasPrefix("application/ld+json") == true,
                   let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) { readJSON(json) }
            case "style", "textarea", "title": _ = cursor.through("</\(tag)")
            default: break
            }
        }
        // Prefer the direct files when a page also advertises HLS renditions.
        let direct = videos.filter { $0.kind == .video }
        if !direct.isEmpty { return direct }
        return hasVideo || !videos.isEmpty ? videos : images
    }

    /// Consume tags once, including quoted attribute values containing '>' and arbitrary whitespace.
    private struct Tags {
        var text: Substring

        mutating func through(_ marker: String) -> Substring {
            let source = text
            while let first = marker.first, let start = text.firstIndex(of: first) {
                let part = source[start...].prefix(marker.count)
                text = source[start...].dropFirst()
                guard part.lowercased() == marker else { continue }
                let tail = source[part.endIndex...].drop(while: { $0.isWhitespace })
                guard tail.first == ">" else { continue }
                text = tail.dropFirst()
                return source[..<start]
            }
            text = ""
            return ""
        }

        mutating func take(_ predicate: (Character) -> Bool) -> Substring {
            let part = text.prefix(while: predicate)
            text = text[part.endIndex...]
            return part
        }

        mutating func next() -> (String, [String: String])? {
            while let start = text.firstIndex(of: "<") {
                text = text[start...].dropFirst()
                if text.hasPrefix("!--") { _ = through("--"); continue }
                let name = take { !$0.isWhitespace && $0 != ">" && $0 != "<" }.lowercased()
                var attrs = [String: String]()
                while let c = text.first, c != "<" {
                    if c == ">" { text.removeFirst(); break }
                    if c.isWhitespace || c == "/" || c == "=" { text.removeFirst(); continue }
                    let key = take { !$0.isWhitespace && !"=<>/".contains($0) }.lowercased()
                    _ = take { $0.isWhitespace }
                    guard text.first == "=" else { continue }
                    text.removeFirst()
                    _ = take { $0.isWhitespace }
                    let value: Substring
                    if let quote = text.first, quote == "'" || quote == "\"" {
                        text.removeFirst()
                        value = take { $0 != quote }
                        if !text.isEmpty { text.removeFirst() }
                    } else {
                        value = take { !$0.isWhitespace && $0 != ">" && $0 != "<" }
                    }
                    if attrs[key] == nil, ["src", "href", "type", "property", "name", "content"].contains(key) {
                        attrs[key] = String(value)
                    }
                }
                return (name, attrs)
            }
            return nil
        }
    }

    private static func unescape(_ value: String) -> String {
        let names = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "sol": "/", "colon": ":"]
        var rest = value[...], result = ""
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            rest = rest[amp...].dropFirst()
            if let end = rest.prefix(12).firstIndex(of: ";") {
                let code = rest[..<end].lowercased()
                let hex = code.hasPrefix("#x")
                if let named = names[code] {
                    result += named
                    rest = rest[end...].dropFirst()
                    continue
                }
                if code.hasPrefix("#"), let number = UInt32(code.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                   let scalar = Unicode.Scalar(number) {
                    result.unicodeScalars.append(scalar)
                    rest = rest[end...].dropFirst()
                    continue
                }
            }
            result += "&"
        }
        return result + rest
    }
}
