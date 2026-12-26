import Foundation

/// Reads attachments from a single public mastodon.social status.
/// https://docs.joinmastodon.org/methods/statuses/#get
enum MastodonExtractor {
    private static let host = "mastodon.social"
    private static let mediaHost = "files.mastodon.social"
    private static let images = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "tif", "tiff", "bmp"]
    private static let videos = ["mp4", "mov", "m4v", "3gp", "3g2", "avi", "mkv", "webm"]

    static func request(for url: URL) -> URL? {
        guard let address = Address(url, permitsEmbed: true) else { return nil }
        return URL(string: "https://" + host + "/api/v1/statuses/" + address.id)
    }

    static func parse(_ data: Data, responseURL: URL) throws -> [MediaLink]? {
        guard let api = safeURL(responseURL, host: host), let path = pathSegments(api),
              path.count == 4, path.prefix(3).elementsEqual(["api", "v1", "statuses"]) else { return nil }
        let expected = String(path[3])
        guard api.query == nil, isID(expected),
              let status = try? JSONDecoder().decode(Status.self, from: data),
              status.id == expected, status.visibility == "public", !status.sensitive, status.reblog == nil,
              let canonical = Status.address(status.url), let activity = Status.address(status.uri),
              canonical.id == expected, activity.id == expected, canonical.username == activity.username
        else { throw LinkError.noMedia("Mastodon") }

        var seen = Set<String>()
        let links = status.mediaAttachments.compactMap { attachment -> MediaLink? in
            guard let id = attachment.id, attachment.remoteURL == nil, isID(id),
                  let raw = attachment.url, let original = asset(raw, id: id, style: "original") else { return nil }
            let ext = original.pathExtension.lowercased()
            let kind: MediaKind
            switch attachment.type {
            case "image" where images.contains(ext): kind = .image
            case "video" where videos.contains(ext), "gifv" where ext == "mp4": kind = .video
            default: return nil
            }
            guard seen.insert(id).inserted else { return nil }
            let preview = attachment.previewURL.flatMap { thumbnail -> URL? in
                guard let small = asset(thumbnail, id: id, style: "small"),
                      images.contains(small.pathExtension.lowercased()) else { return nil }
                return small
            }
            return MediaLink(url: original, kind: kind, referer: nil,
                             isAnimated: attachment.type == "gifv", previewURL: preview)
        }
        guard !links.isEmpty else { throw LinkError.noMedia("Mastodon") }
        return links
    }

    private static func asset(_ raw: String, id: String, style: String) -> URL? {
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https",
              let secure = safeURL(url, host: mediaHost), let path = pathSegments(secure),
              path.count >= 5, path.prefix(2).elementsEqual(["media_attachments", "files"]),
              path[path.count - 2] == style, let filename = path.last,
              filename.first != ".", (1...255).contains(filename.utf8.count),
              filename.utf8.allSatisfy({ isUsernameCharacter($0) || $0 == 45 || $0 == 46 }) else { return nil }

        // The attachment ID is zero-padded and divided into groups of three.
        // Both links must refer to this ID, including the preview's storage path.
        let groups = path.dropFirst(2).dropLast(2)
        guard groups.allSatisfy({ $0.utf8.count == 3 && $0.utf8.allSatisfy(isDigit) }),
              groups.joined().drop(while: { $0 == "0" }) == id,
              var components = URLComponents(url: secure, resolvingAgainstBaseURL: false) else { return nil }
        components.percentEncodedQuery = nil
        return components.url
    }

    private static func safeURL(_ url: URL, host: String) -> URL? {
        guard let safe = try? ShareURL.secure(url), safe.host?.lowercased() == host else { return nil }
        return safe
    }

    private static func pathSegments(_ url: URL) -> [Substring]? {
        guard let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              path.hasPrefix("/") else { return nil }
        return path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
    }

    private static func isID(_ value: String) -> Bool {
        value.first != "0" && (1...19).contains(value.utf8.count) && value.utf8.allSatisfy(isDigit)
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }

    private static func isUsernameCharacter(_ byte: UInt8) -> Bool {
        isDigit(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
    }

    private struct Address {
        let id: String
        let username: String

        init?(_ url: URL, permitsEmbed: Bool) {
            guard let page = MastodonExtractor.safeURL(url, host: host),
                  var path = MastodonExtractor.pathSegments(page) else { return nil }
            if path.last == "" { path.removeLast() }
            if permitsEmbed, path.last == "embed" { path.removeLast() }
            let user: Substring
            if path.count == 2, path[0].hasPrefix("@") || path[0].hasPrefix("%40") {
                user = path[0].dropFirst(path[0].hasPrefix("@") ? 1 : 3)
            } else if path.count == 4, path[0] == "users", path[2] == "statuses" {
                user = path[1]
            } else {
                return nil
            }
            guard (1...30).contains(user.utf8.count), user.utf8.allSatisfy(isUsernameCharacter),
                  let tail = path.last, MastodonExtractor.isID(String(tail)) else { return nil }
            id = String(tail)
            username = user.lowercased()
        }
    }

    private struct Status: Decodable {
        struct Reblog: Decodable { let id: String }
        let id: String
        let uri: String
        let url: String
        let visibility: String
        let sensitive: Bool
        let reblog: Reblog?
        let mediaAttachments: [Attachment]

        private enum CodingKeys: String, CodingKey {
            case id, uri, url, visibility, sensitive, reblog
            case mediaAttachments = "media_attachments"
        }

        static func address(_ raw: String) -> Address? {
            guard let url = URL(string: raw), url.scheme?.lowercased() == "https" else { return nil }
            return Address(url, permitsEmbed: false)
        }
    }

    private struct Attachment: Decodable {
        let id: String?
        let type: String?
        let url: String?
        let remoteURL: String?
        let previewURL: String?

        private enum CodingKeys: String, CodingKey {
            case id, type, url
            case remoteURL = "remote_url"
            case previewURL = "preview_url"
        }
    }
}
