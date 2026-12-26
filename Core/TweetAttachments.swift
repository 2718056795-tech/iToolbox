import Foundation

enum TweetAttachments {
    private typealias Object = [String: Any]

    static func parse(_ data: Data, expectedID: String, includeQuote: Bool) throws -> [MediaLink] {
        guard isID(expectedID), let response = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw LinkError.noMedia("X")
        }
        if let value = response["code"] {
            guard let code = value as? Int, (100...599).contains(code) else { throw LinkError.noMedia("X") }
            if code != 200 { throw LinkError.http(code) }
        }
        // V2's status can be null or a tombstone. Never replace it with a legacy tweet.
        guard let post = (response["status"] ?? response["tweet"]) as? Object,
              let id = post["id"] as? String, isID(id), isPublicPost(post) else {
            throw LinkError.noMedia("X")
        }

        let origin: MediaOrigin
        if id == expectedID {
            origin = .original
        } else {
            guard isRepost(post, originalID: id) else { throw LinkError.noMedia("X") }
            origin = .reposted(screenName(post["author"]))
        }

        var attachments = links(in: post, origin: origin)
        if includeQuote, let quote = post["quote"] as? Object,
           let quoteID = quote["id"] as? String, isID(quoteID), quoteID != id, quoteID != expectedID,
           isPublicPost(quote), quote["possibly_sensitive"] as? Bool != true {
            attachments += links(in: quote, origin: .quoted(screenName(quote["author"])))
        }
        var seen = Set<URL>()
        return attachments.filter { seen.insert($0.url).inserted }
    }

    private static func isID(_ value: String) -> Bool {
        (1...20).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func isPublicPost(_ post: Object) -> Bool {
        if let type = post["type"] as? String, type != "status" { return false }
        if let provider = post["provider"] as? String, provider != "twitter" { return false }
        return (post["author"] as? Object)?["protected"] as? Bool != true
    }

    private static func isRepost(_ post: Object, originalID: String) -> Bool {
        guard let reposter = post["reposted_by"] as? Object,
              let reposterID = reposter["id"] as? String, isID(reposterID), screenName(reposter) != nil,
              let value = post["url"] as? String, let url = URL(string: value),
              let permalink = try? ShareURL.secure(url),
              ["x.com", "www.x.com", "twitter.com", "www.twitter.com"].contains(permalink.host?.lowercased() ?? "") else {
            return false
        }
        let parts = permalink.pathComponents
        return parts.count >= 3 && parts[parts.count - 2] == "status" && parts.last == originalID
    }

    private static func screenName(_ user: Any?) -> String? {
        guard let name = (user as? Object)?["screen_name"] as? String,
              (1...15).contains(name.utf8.count),
              name.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || $0 == 95 }) else { return nil }
        return name
    }

    private static func links(in post: Object, origin: MediaOrigin) -> [MediaLink] {
        guard let media = post["media"] as? Object else { return [] }
        let all = media["all"] as? [Object] ?? []
        let photos = media["photos"] as? [Object] ?? []
        let videos = media["videos"] as? [Object] ?? []
        let entries = all.isEmpty ? photos + videos : all
        var seen = Set<String>()
        return entries.compactMap { item in
            let link: MediaLink?
            switch item["type"] as? String {
            case "photo", "image": link = photo(item["url"], origin: origin)
            case "video": link = video(item, animated: false, origin: origin)
            case "gif", "animated_gif": link = video(item, animated: true, origin: origin)
            default: return nil
            }
            guard let link else { return nil }
            if let id = item["id"] as? String, !id.isEmpty, !seen.insert(id).inserted { return nil }
            return link
        }
    }

    private static func photo(_ value: Any?, origin: MediaOrigin) -> MediaLink? {
        guard let source = cdnURL(value, host: "pbs.twimg.com"), source.path.hasPrefix("/media/"),
              let original = TweetMedia.photo(source, size: "orig"), isImageURL(original) else { return nil }
        let alternatives = source != original && !TweetMedia.isResizedPhoto(source) ? [source] : []
        return MediaLink(url: original, kind: .image, referer: nil, alternatives: alternatives,
                         previewURL: TweetMedia.photo(source, size: "small"), origin: origin)
    }

    private static func video(_ entry: Object, animated: Bool, origin: MediaOrigin) -> MediaLink? {
        let formats = (entry["formats"] as? [Object] ?? []).filter { $0["container"] as? String == "mp4" }
        let variants = (entry["variants"] as? [Object] ?? []).filter { $0["content_type"] as? String == "video/mp4" }
        let ordered = (formats + variants).sorted { ($0["bitrate"] as? Int ?? 0) > ($1["bitrate"] as? Int ?? 0) }
        let renditions = ordered.compactMap { videoURL($0["url"], extensions: ["mp4"]) }
        let direct = videoURL(entry["url"], extensions: ["mp4", "mov", "m4v"])
        var seen = Set<URL>()
        let sources = (renditions + (direct.map { [$0] } ?? [])).filter { seen.insert($0).inserted }
        guard let primary = sources.first else { return nil }

        let cover: URL? = cdnURL(entry["thumbnail_url"], host: "pbs.twimg.com").flatMap { url in
            let prefixes = ["/media/", "/ext_tw_video_thumb/", "/amplify_video_thumb/", "/tweet_video_thumb/"]
            return prefixes.contains { url.path.hasPrefix($0) } && isImageURL(url) ? url : nil
        }
        return MediaLink(url: primary, kind: .video, referer: nil, isAnimated: animated,
                         alternatives: Array(sources.dropFirst().prefix(3)), previewURL: cover, origin: origin)
    }

    private static func videoURL(_ value: Any?, extensions: Set<String>) -> URL? {
        guard let url = cdnURL(value, host: "video.twimg.com"),
              extensions.contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }

    private static func isImageURL(_ url: URL) -> Bool {
        let extensions = ["jpg", "jpeg", "png", "gif", "webp", "avif", "heic", "heif", "bmp", "tif", "tiff"]
        let pathExtension = url.pathExtension.split(separator: ":", maxSplits: 1).first?.lowercased()
        let format = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "format" }?.value?.lowercased()
        return url.pathComponents.count >= 3 && [pathExtension, format].compactMap { $0 }.allSatisfy(extensions.contains)
    }

    private static func cdnURL(_ value: Any?, host: String) -> URL? {
        guard let string = value as? String, let url = URL(string: string),
              let safe = try? ShareURL.secure(url), safe.host?.lowercased() == host,
              !safe.pathComponents.contains(".."), !safe.pathComponents.contains(".") else { return nil }
        return safe
    }
}
