import Foundation

/// PinResource and video-list paths adapted from yt-dlp (Unlicense):
/// https://github.com/yt-dlp/yt-dlp/blob/525b8ebc637f3b8c85172755d6a606bd741b4080/yt_dlp/extractor/pinterest.py
enum PinterestExtractor {
    private typealias Object = [String: Any]
    private static let host = "www.pinterest.com"
    private static let resource = ["resource", "PinResource", "get"]
    private static let label = "Pinterest"

    static func request(for url: URL) -> URL? {
        guard let secure = try? ShareURL.secure(url) else { return nil }
        let path = components(of: secure)
        if secure.host?.lowercased() == "pin.it", path.count == 1,
           (1...32).contains(path[0].utf8.count),
           path[0].utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) {
            // Follow Pinterest's public redirect before extracting the pin ID.
            return URL(string: "https://pin.it/" + path[0])
        }
        guard ShareURL.matches(secure, "pinterest.com"), (2...3).contains(path.count),
              path[0] == "pin", path.count == 2 || path[2] == "sent",
              let id = path[1].components(separatedBy: "--").last, isPinID(id),
              let payload = try? JSONSerialization.data(withJSONObject: [
                  "options": ["field_set_key": "unauth_react_main_pin", "id": id]
              ], options: [.sortedKeys]) else { return nil }
        var api = URLComponents()
        api.scheme = "https"
        api.host = host
        api.path = "/" + resource.joined(separator: "/") + "/"
        api.queryItems = [URLQueryItem(name: "data", value: String(decoding: payload, as: UTF8.self))]
        return api.url
    }

    static func parse(_ data: Data, responseURL: URL) throws -> [MediaLink]? {
        guard let secure = try? ShareURL.secure(responseURL), secure.host?.lowercased() == host,
              components(of: secure) == resource else { return nil }
        guard let expectedID = requestedID(in: secure),
              let body = try? JSONSerialization.jsonObject(with: data) as? Object,
              let response = body["resource_response"] as? Object,
              response["status"] as? String == "success",
              let pin = response["data"] as? Object, pin["id"] as? String == expectedID,
              let page = URL(string: "https://" + host + "/pin/" + expectedID + "/")
        else { throw LinkError.noMedia(label) }

        let images = pin["images"] as? Object ?? [:]
        let preview = ["474x", "236x", "736x"]
            .lazy.compactMap { imageURL(images[$0]) }.first
        if let formats = videoFormats(in: pin) {
            let urls = directVideos(in: formats)
            guard let first = urls.first else { throw LinkError.noMedia(label) }
            return [MediaLink(url: first, kind: .video, referer: page,
                              alternatives: Array(urls.dropFirst().prefix(3)),
                              previewURL: preview ?? imageURL(images["orig"]))]
        }
        // A cover for a story, carousel, or external embed isn't the pinned original.
        guard pin["is_video"] as? Bool != true, pin["videos"] as? Object == nil,
              pin["story_pin_data"] as? Object == nil, pin["carousel_data"] as? Object == nil,
              (pin["embed"] as? Object)?["src"] as? String == nil,
              let original = imageURL(images["orig"]), original.path.hasPrefix("/originals/")
        else { throw LinkError.noMedia(label) }
        return [MediaLink(url: original, kind: .image, referer: page, previewURL: preview)]
    }

    private static func components(of url: URL) -> [String] {
        url.path.split(separator: "/").map(String.init)
    }

    private static func isPinID(_ id: String) -> Bool {
        (1...22).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func requestedID(in url: URL) -> String? {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let value = query.first(where: { $0.name == "data" })?.value,
              let container = try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? Object,
              let options = container["options"] as? Object,
              options["field_set_key"] as? String == "unauth_react_main_pin",
              let id = options["id"] as? String, isPinID(id)
        else { return nil }
        return id
    }

    private static func videoFormats(in pin: Object) -> Object? {
        if let videos = pin["videos"] as? Object, let formats = videos["video_list"] as? Object {
            return formats
        }
        guard let story = pin["story_pin_data"] as? Object, let pages = story["pages"] as? [Object] else { return nil }
        for page in pages {
            for block in page["blocks"] as? [Object] ?? [] {
                if let video = block["video"] as? Object, let formats = video["video_list"] as? Object { return formats }
            }
        }
        return nil
    }

    private static func directVideos(in formats: Object) -> [URL] {
        let candidates = formats.values.compactMap { entry -> (url: URL, width: Int, height: Int)? in
            guard let format = entry as? Object, let url = cdnURL(format["url"]),
                  url.path.hasPrefix("/videos/"), url.pathExtension.lowercased() == "mp4"
            else { return nil }
            return (url, format["width"] as? Int ?? 0, format["height"] as? Int ?? 0)
        }
        let ordered = candidates.sorted {
            if $0.width != $1.width { return $0.width > $1.width }
            if $0.height != $1.height { return $0.height > $1.height }
            return $0.url.absoluteString < $1.url.absoluteString
        }
        var seen = Set<URL>()
        return ordered.map(\.url).filter { seen.insert($0).inserted }
    }

    private static func imageURL(_ entry: Any?) -> URL? {
        guard let image = entry as? Object, let url = cdnURL(image["url"]),
              ["jpg", "jpeg", "png", "webp", "gif", "avif"].contains(url.pathExtension.lowercased())
        else { return nil }
        return url
    }

    private static func cdnURL(_ value: Any?) -> URL? {
        guard let value = value as? String, let url = URL(string: value),
              let secure = try? ShareURL.secure(url), ShareURL.matches(secure, "pinimg.com") else { return nil }
        return secure
    }
}
