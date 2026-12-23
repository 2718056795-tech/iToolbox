import Foundation
#if canImport(AVFoundation)
import AVFoundation
import ImageIO
#endif

enum MediaResolver {
    typealias Fetch = (URL, URL?, URL?) async throws -> MediaResponse

    static func resolve(_ text: String, fetch: Fetch = MediaTransfer.get) async throws -> [MediaLink] {
        let initial = try ShareURL.extract(text)
        let (response, url) = try await follow(initial, fetch: fetch)
        try Task.checkCancellation()
        switch response {
        case .media(let format):
            return [MediaLink(url: url, kind: format.kind, referer: nil)]
        case .redirect: throw LinkError.redirect
        case .page(let data):
            if HLSDownloader.isPlaylist(data) {
                return [MediaLink(url: url, kind: .hls, referer: nil)]
            }
            var links: [MediaLink]
            let name: String
            if url.host?.lowercased() == "api.fxtwitter.com" {
                name = "X"
                do { links = try TweetMedia.parse(data) }
                catch let error as LinkError { throw error }
                catch { throw LinkError.noMedia(name) }
            } else {
                let html = String(decoding: data, as: UTF8.self)
                if ShareURL.isRed(url) || ShareURL.isDouyin(url) {
                    name = ShareURL.isRed(url) ? "小红书" : "抖音"
                    links = ChineseMediaParser.parse(html, pageURL: url)
                    if links.isEmpty {
                        // Unavailable posts often have an og:image containing a generic logo or cover.
                        links = WebMediaParser.parse(html, pageURL: url).filter { $0.kind != .image }
                    }
                } else {
                    name = "此网页"
                    links = WebMediaParser.parse(html, pageURL: url)
                }
            }
            try Task.checkCancellation()
            var seen = Set<URL>()
            let valid = links.compactMap { item -> MediaLink? in
                guard let url = try? ShareURL.secure(item.url), seen.insert(url).inserted else { return nil }
                return MediaLink(url: url, kind: item.kind, referer: item.referer.flatMap(ShareURL.origin), isAnimated: item.isAnimated)
            }
            guard !valid.isEmpty else { throw LinkError.noMedia(name) }
            return Array(valid.prefix(100))
        }
    }

    static func download(_ item: MediaLink, to directory: URL, index: Int, progress: Progress? = nil,
                         fetch: Fetch? = nil) async throws -> URL {
        if item.kind == .hls {
            return try await HLSDownloader.save(item, to: directory, index: index, progress: progress, fetch: fetch)
        }
        let transfer: Fetch = fetch ?? { url, origin, path in
            try await MediaTransfer.get(url, referer: origin, destination: path, progress: progress)
        }
        let part = directory.appendingPathComponent(UUID().uuidString + ".part")
        defer { try? FileManager.default.removeItem(at: part) }
        let (response, _) = try await follow(item.url, referer: item.referer, destination: part, fetch: transfer)
        try Task.checkCancellation()
        guard case .media(let format) = response, format.kind == item.kind else { throw LinkError.invalidFile }
        // AVFoundation may use the local extension to choose a demuxer.
        let typed = part.appendingPathExtension(format.ext)
        try FileManager.default.moveItem(at: part, to: typed)
        defer { try? FileManager.default.removeItem(at: typed) }
        #if canImport(AVFoundation)
        if item.kind == .image {
            guard let source = CGImageSourceCreateWithURL(typed as CFURL, nil),
                  CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete else {
                throw LinkError.invalidFile
            }
        } else if format.ext != "webm" {
            let asset = AVURLAsset(url: typed)
            guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else {
                throw LinkError.invalidFile
            }
        }
        #endif
        try Task.checkCancellation()
        let name = String(format: "iToolbox-%03d", index) + "." + format.ext
        let file = directory.appendingPathComponent(name)
        do { try FileManager.default.moveItem(at: typed, to: file) }
        catch { throw LinkError.storage }
        return file
    }

    static func follow(_ url: URL, referer: URL? = nil, destination: URL? = nil,
                               fetch: Fetch) async throws -> (MediaResponse, URL) {
        var next = url
        var visited = Set<URL>()
        for _ in 0..<9 {
            try Task.checkCancellation()
            let target = try ShareURL.secure(next)
            let request = destination == nil ? ShareURL.requestURL(for: target) : target
            guard visited.insert(request).inserted else { throw LinkError.redirect }
            let result = try await fetch(request, referer, destination)
            guard case .redirect(let redirect) = result else { return (result, request) }
            next = redirect
        }
        throw LinkError.redirect
    }
}
