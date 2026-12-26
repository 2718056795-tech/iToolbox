import Foundation

/// Resolves one Commons File page through MediaWiki's public Imageinfo API.
enum CommonsExtractor {
    private static let host = "commons.wikimedia.org"
    private static let mobileHost = "commons.m.wikimedia.org"
    private static let apiPath = "/w/api.php"
    private static let label = "维基共享资源"
    private static let parameters = [
        URLQueryItem(name: "action", value: "query"),
        URLQueryItem(name: "format", value: "json"),
        URLQueryItem(name: "formatversion", value: "2"),
        URLQueryItem(name: "prop", value: "imageinfo"),
        URLQueryItem(name: "iiprop", value: "url|mime|size"),
        URLQueryItem(name: "iiurlwidth", value: "320"),
        URLQueryItem(name: "redirects", value: "1")
    ]

    static func isSite(_ url: URL) -> Bool {
        guard let domain = (try? ShareURL.secure(url))?.host?.lowercased() else { return false }
        return domain == host || domain == mobileHost
    }

    static func request(for url: URL) -> URL? {
        guard isSite(url), var page = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // index.php uses form query semantics, where a literal "+" is a space.
        page.percentEncodedQuery = page.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        let query = page.queryItems ?? []
        guard !query.contains(where: { ["oldid", "diff", "curid", "titles"].contains($0.name) }),
              query.filter({ $0.name == "action" }).allSatisfy({ $0.value == "view" }) else { return nil }
        let rawTitle: String?
        if page.percentEncodedPath.hasPrefix("/wiki/") {
            guard !query.contains(where: { $0.name == "title" }) else { return nil }
            rawTitle = page.percentEncodedPath.dropFirst("/wiki/".count).removingPercentEncoding
        } else if page.percentEncodedPath == "/w/index.php" {
            rawTitle = singleValue("title", in: query)
        } else {
            return nil
        }
        guard let rawTitle else { return nil }
        let title: FileTitle
        if let filePage = FileTitle(rawTitle) {
            title = filePage
        } else {
            let aliases = ["special:filepath/", "special:redirect/file/"]
            // These aliases can return a thumbnail or a different revision.
            // Only resolve a bare filename, leaving share tracking on the device.
            guard query.allSatisfy({ $0.name == "title" || $0.name.hasPrefix("utm_") }),
                  let alias = aliases.first(where: { rawTitle.lowercased().hasPrefix($0) }),
                  let file = FileTitle("File:" + rawTitle.dropFirst(alias.count)) else { return nil }
            title = file
        }

        var api = URLComponents()
        api.scheme = "https"
        api.host = host
        api.path = apiPath
        api.queryItems = parameters + [URLQueryItem(name: "titles", value: "File:" + title.name)]
        // Preserve a plus sign in the actual filename through MediaWiki's query parser.
        api.percentEncodedQuery = api.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return api.url
    }

    static func parse(_ data: Data, responseURL: URL) throws -> [MediaLink]? {
        guard let url = try? ShareURL.secure(responseURL), url.host?.lowercased() == host,
              let request = URLComponents(url: url, resolvingAgainstBaseURL: false),
              request.percentEncodedPath == apiPath else { return nil }
        let query = request.queryItems ?? []
        if let action = singleValue("action", in: query), action != "query" { return nil }
        if let property = singleValue("prop", in: query), property != "imageinfo" { return nil }
        guard query.count == parameters.count + 1,
              parameters.allSatisfy({ singleValue($0.name, in: query) == $0.value }),
              let requested = singleValue("titles", in: query).flatMap(FileTitle.init),
              let reply = try? JSONDecoder().decode(Response.self, from: data) else {
            throw LinkError.noMedia(label)
        }
        if let error = reply.error {
            switch error.code {
            case "readapidenied", "permissiondenied", "protectedpage",
                 "badaccess-groups", "badaccess-group0", "notloggedin": throw LinkError.http(403)
            case "ratelimited": throw LinkError.http(429)
            default: throw LinkError.noMedia(label)
            }
        }
        guard let result = reply.query, result.pages.count == 1, let page = result.pages.first,
              page.ns == 6, let title = FileTitle(page.title),
              let expected = result.fileTitle(for: requested), title.isSamePage(as: expected) else {
            throw LinkError.noMedia(label)
        }
        if page.missing == true { throw LinkError.http(404) }
        if page.filehidden == true { throw LinkError.http(403) }
        guard page.invalid != true, page.imagerepository == "local",
              let info = page.imageinfo, info.count == 1, let file = info.first else {
            throw LinkError.noMedia(label)
        }
        if file.filehidden == true { throw LinkError.http(403) }
        guard let size = file.size, size > 0, let mime = file.mime,
              let original = file.url.flatMap({ uploadURL($0) }), let path = uploadPath(original),
              path.count == 5, isStorageKey(path[2], path[3]), path[4] == title.name,
              let kind = mediaKind(mime: mime, extension: original.pathExtension) else {
            throw LinkError.invalidFile
        }
        guard size <= MediaFormat.maximumFileBytes else { throw LinkError.tooLarge }
        let preview = file.thumburl.flatMap { uploadURL($0, permitsThumbnailHost: true) }.flatMap { thumbnail -> URL? in
            guard let thumbPath = uploadPath(thumbnail), thumbPath.count == 7, thumbPath[2] == "thumb",
                  thumbPath[3...5].elementsEqual(path[2...4]),
                  isThumbnail(thumbPath[6], of: path[4], suffix: thumbnail.pathExtension)
            else { return nil }
            return thumbnail
        }
        return [MediaLink(url: original, kind: kind, referer: nil, previewURL: preview,
                          originalBytes: size)]
    }

    private static func singleValue(_ name: String, in items: [URLQueryItem]) -> String? {
        let matches = items.filter { $0.name == name }
        return matches.count == 1 ? matches.first?.value : nil
    }

    private static func uploadURL(_ raw: String, permitsThumbnailHost: Bool = false) -> URL? {
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https",
              let secure = try? ShareURL.secure(url), let domain = secure.host?.lowercased(),
              domain == "upload.wikimedia.org" || (permitsThumbnailHost && domain == "thumb.wikimedia.org"),
              var parts = URLComponents(url: secure, resolvingAgainstBaseURL: false) else { return nil }
        // Public storage paths need no UTM or other query parameters.
        parts.percentEncodedQuery = nil
        return parts.url
    }

    private static func uploadPath(_ url: URL) -> [String]? {
        guard let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              path.hasPrefix("/wikipedia/commons/") else { return nil }
        let components = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        let decoded = components.compactMap { $0.removingPercentEncoding }
        guard decoded.count == components.count,
              decoded.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\\") })
        else { return nil }
        return decoded
    }

    private static func isStorageKey(_ first: String, _ second: String) -> Bool {
        first.utf8.count == 1 && second.utf8.count == 2 && second.hasPrefix(first) &&
            second.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func isThumbnail(_ rendition: String, of name: String, suffix: String) -> Bool {
        guard ["jpg", "jpeg", "png", "gif", "webp", "avif"].contains(suffix.lowercased()),
              let width = rendition.range(of: #"(?:^|-)[1-9][0-9]*px-"#, options: .regularExpression)
        else { return false }
        let image = rendition[width.upperBound...]
        return image == name || image == name + "." + suffix || image == "-" + name + "." + suffix ||
            image == "thumbnail." + suffix
    }

    private static func mediaKind(mime: String, extension suffix: String) -> MediaKind? {
        let format: (MediaKind, [String])
        switch mime.lowercased() {
        case "image/jpeg": format = (.image, ["jpg", "jpeg"])
        case "image/png": format = (.image, ["png"])
        case "image/gif": format = (.image, ["gif"])
        case "image/webp": format = (.image, ["webp"])
        case "image/heic", "image/heif": format = (.image, ["heic", "heif"])
        case "image/avif": format = (.image, ["avif"])
        case "image/tiff": format = (.image, ["tif", "tiff"])
        case "image/bmp", "image/x-bmp", "image/x-ms-bmp": format = (.image, ["bmp"])
        case "video/mp4", "video/x-m4v": format = (.video, ["mp4", "m4v"])
        case "video/quicktime": format = (.video, ["mov"])
        case "video/3gpp": format = (.video, ["3gp"])
        case "video/3gpp2": format = (.video, ["3g2"])
        case "video/x-msvideo", "video/avi", "video/vnd.avi": format = (.video, ["avi"])
        case "video/x-matroska", "video/matroska": format = (.video, ["mkv"])
        case "video/webm": format = (.video, ["webm"])
        default: return nil
        }
        return format.1.contains(suffix.lowercased()) ? format.0 : nil
    }

    private struct FileTitle {
        let name: String

        init?(_ raw: String) {
            guard let colon = raw.firstIndex(of: ":"), raw[..<colon].lowercased() == "file" else { return nil }
            let name = raw[raw.index(after: colon)...]
                .split(whereSeparator: { $0 == "_" || $0 == " " }).joined(separator: "_")
                .precomposedStringWithCanonicalMapping
            guard (1...255).contains(name.utf8.count), name != ".", name != "..",
                  !name.contains(where: { "#<>[]|{}\\/".contains($0) }),
                  name.unicodeScalars.allSatisfy({ $0.value >= 32 && !(127...159).contains($0.value) })
            else { return nil }
            self.name = name
        }

        func isSamePage(as other: Self) -> Bool {
            // The namespace and the first letter normalize on Commons. Keep the rest,
            // including the extension's spelling, case-sensitive.
            pageKey == other.pageKey
        }

        var pageKey: String {
            name.prefix(1).uppercased() + name.dropFirst()
        }
    }

    private struct Response: Decodable {
        struct Failure: Decodable { let code: String }
        let error: Failure?
        let query: Query?
    }

    private struct Query: Decodable {
        struct TitleChange: Decodable {
            let from: String
            let to: String
        }

        let pages: [Page]
        let normalized: [TitleChange]?
        let redirects: [TitleChange]?

        func fileTitle(for requested: FileTitle) -> FileTitle? {
            var title = requested
            for change in normalized ?? [] {
                guard let from = FileTitle(change.from), from.isSamePage(as: title),
                      let to = FileTitle(change.to), to.isSamePage(as: title) else { return nil }
                title = to
            }
            var visited: Set<String> = [title.pageKey]
            for change in redirects ?? [] {
                guard let from = FileTitle(change.from), from.isSamePage(as: title),
                      let to = FileTitle(change.to), visited.insert(to.pageKey).inserted else { return nil }
                title = to
            }
            return title
        }
    }

    private struct Page: Decodable {
        let ns: Int
        let title: String
        let missing: Bool?
        let invalid: Bool?
        let filehidden: Bool?
        let imagerepository: String?
        let imageinfo: [ImageInfo]?
    }

    private struct ImageInfo: Decodable {
        let size: Int?
        let mime: String?
        let url: String?
        let thumburl: String?
        let filehidden: Bool?
    }
}
