import XCTest
@testable import ToolboxCore

final class PublicPostExtractorTests: XCTestCase {
    func testPublicStreamableShareAndEmbedURLsProduceTheSameAPIRequest() throws {
        for source in ["https://streamable.com/Clip_42?share=discard",
                       "https://streamable.com/e/Clip_42", "https://streamable.com/s/Clip_42/share-code/"] {
            let request = try XCTUnwrap(PublicPostExtractor.request(for: url(source)))
            XCTAssertEqual(request.absoluteString, "https://ajax.streamable.com/videos/Clip_42")
        }
        for source in ["https://streamable.com.invalid.example/Clip_42", "https://x@streamable.com/Clip_42",
                       "https://streamable.com/e/Clip_42/extra", "https://streamable.com/e/a%2Fb"] {
            XCTAssertNil(PublicPostExtractor.request(for: url(source)), source)
        }
    }

    func testStreamableSelectsDirectQualityAndKeepsSafeAlternatives() throws {
        let json = #"""
        {"status":2,"thumbnail_url":"//cdn-east.streamable.com/image/cover.jpg","files":{
          "mp4-mobile":{"url":"//cdn-east.streamable.com/video/low.mp4","height":480},
          "mp4":{"url":"//cdn-east.streamable.com/video/high.mp4?token=a%2Bb","height":1080},
          "copy":{"url":"https://cdn-east.streamable.com/video/high.mp4?token=a%2Bb","height":1080},
          "foreign":{"url":"https://cdn.invalid.example/video/a.mp4","height":2160},
          "playlist":{"url":"https://cdn-east.streamable.com/video/index.m3u8","height":2160},
          "segment":{"url":"https://cdn-east.streamable.com/video/init.m4s","height":2160}
        }}
        """#
        let request = try XCTUnwrap(PublicPostExtractor.request(for: url("https://streamable.com/testclip")))
        let result = try XCTUnwrap(PublicPostExtractor.parse(Data(json.utf8), responseURL: request))
        XCTAssertEqual(result.count, 1)
        let item = try XCTUnwrap(result.first)
        XCTAssertEqual(item.kind, .video)
        XCTAssertEqual(item.url.absoluteString, "https://cdn-east.streamable.com/video/high.mp4?token=a%2Bb")
        XCTAssertEqual(item.alternatives.map(\.lastPathComponent), ["low.mp4"])
        XCTAssertEqual(item.fallbackPlaylist?.lastPathComponent, "index.m3u8")
        XCTAssertEqual(item.previewURL?.lastPathComponent, "cover.jpg")
        XCTAssertEqual(item.referer?.absoluteString, "https://streamable.com/")
    }

    func testStreamableRejectsPendingAndDecorations() throws {
        let request = try XCTUnwrap(PublicPostExtractor.request(for: url("https://streamable.com/testclip")))
        for json in [#"{"status":1,"files":{"mp4":{"url":"//cdn.streamable.com/video/x.mp4"}}}"#,
                     #"{"status":2,"thumbnail_url":"//cdn.streamable.com/image/x.jpg","files":{}}"#,
                     #"{"status":2,"files":{"mp4":{"url":"//cdn.streamable.com/video/index.mpd"}}}"#,
                     "<html>Login</html>"] {
            try expectNoMedia("Streamable", json: json, request: request)
        }
        XCTAssertNil(try PublicPostExtractor.parse(Data(), responseURL: url("https://api.invalid.example/videos/testclip")))
    }

    func testStreamableRejectsAResponseForAnotherShortcode() throws {
        let request = try XCTUnwrap(PublicPostExtractor.request(for: url("https://streamable.com/testclip")))
        let json = #"{"shortcode":"different42","status":2,"files":{"mp4":{"url":"//cdn.streamable.com/video/clip.mp4"}}}"#
        try expectNoMedia("Streamable", json: json, request: request)
        let matching = json.replacingOccurrences(of: "different42", with: "testclip")
        XCTAssertEqual(try PublicPostExtractor.parse(Data(matching.utf8), responseURL: request)?.first?.kind, .video)
    }

    func testStreamableUsesHLSOnlyWhenThePostHasNoDirectFile() throws {
        let request = try XCTUnwrap(PublicPostExtractor.request(for: url("https://streamable.com/testclip")))
        let json = #"{"status":2,"files":{"hls":{"url":"//cdn.streamable.com/video/index.m3u8"}}}"#
        let links = try XCTUnwrap(PublicPostExtractor.parse(Data(json.utf8), responseURL: request))
        XCTAssertEqual(links.map(\.kind), [.hls])
        XCTAssertEqual(links.first?.url.lastPathComponent, "index.m3u8")
    }

    func testPublicPlaylistFallbackAfterUnavailableMP4UsesHLSChecks() async throws {
        let json = #"{"status":2,"files":{"mp4":{"url":"https://cdn.streamable.com/movie.mp4"},"hls":{"url":"https://cdn.streamable.com/main.m3u8"}}}"#
        let links = try await MediaResolver.resolve("https://streamable.com/testclip") { _, _, _ in
            .page(Data(json.utf8))
        }
        let item = try XCTUnwrap(links.first)
        XCTAssertEqual(item.fallbackPlaylist?.lastPathComponent, "main.m3u8")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        var visits: [String] = []
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/MediaCheck/ts/part-0.ts")
        let chunk = try Data(contentsOf: source)
        let output = try await MediaResolver.download(item, to: temp, index: 1, progress: Progress(totalUnitCount: -1)) { url, _, file in
            visits.append(url.lastPathComponent)
            switch url.lastPathComponent {
            case "movie.mp4": XCTAssertNotNil(file); throw LinkError.http(403)
            case "main.m3u8":
                XCTAssertNil(file)
                return .page(Data("#EXTM3U\n#EXTINF:1,\npart.ts\n#EXT-X-ENDLIST".utf8))
            case "part.ts": return .page(chunk)
            default: throw LinkError.invalidFile
            }
        }
        XCTAssertEqual(visits, ["movie.mp4", "main.m3u8", "part.ts"])
        if output.pathExtension == "ts" {
            XCTAssertEqual(try Data(contentsOf: output), chunk)
        } else {
            XCTAssertEqual(output.pathExtension, "mp4")
            let format = try XCTUnwrap(MediaFormat.detect(try Data(contentsOf: output)))
            XCTAssertTrue(try format.validatesVideoContainer(at: output))
        }
        visits = []
        do {
            _ = try await MediaResolver.download(item, to: temp, index: 2) { url, _, _ in
                visits.append(url.lastPathComponent)
                if url.pathExtension == "mp4" { throw LinkError.http(410) }
                return .page(Data("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\n#EXTINF:2,\npart.ts\n#EXT-X-ENDLIST".utf8))
            }
            XCTFail("Protected fallback accepted")
        } catch HLSPlaylist.Issue.protectedContent {}
        XCTAssertEqual(visits, ["movie.mp4","main.m3u8"])
        visits = []
        do {
            _ = try await MediaResolver.download(item, to: temp, index: 3) { url, _, _ in
                visits.append(url.lastPathComponent)
                throw LinkError.storage
            }
            XCTFail("Local failure retried")
        } catch LinkError.storage {}
        XCTAssertEqual(visits, ["movie.mp4"])
    }

    func testBlueskyShareUsesPublicThreadOnly() throws {
        for source in ["https://bsky.app/profile/author.example/post/sample42?share=discard",
                       "https://main.bsky.dev/profile/did%3Aplc%3Atest42/post/sample42"] {
            let request = try XCTUnwrap(PublicPostExtractor.request(for: url(source)))
            XCTAssertEqual(request.host, "public.api.bsky.app")
            XCTAssertEqual(request.path, "/xrpc/app.bsky.feed.getPostThread")
            let expectedActor = source.contains("did%3A") ? "did:plc:test42" : "author.example"
            let query = try XCTUnwrap(URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(query, [.init(name: "uri", value: "at://\(expectedActor)/app.bsky.feed.post/sample42"),
                                   .init(name: "depth", value: "0"), .init(name: "parentHeight", value: "0")])
        }
        for source in ["https://bsky.app.invalid.example/profile/author.example/post/sample42",
                       "https://bsky.app/profile/bad%2Fauthor.example/post/sample42",
                       "https://bsky.app/profile/author.example/post/sample42/replies",
                       "https://bsky.app/profile/not-a-handle/post/sample42"] {
            XCTAssertNil(PublicPostExtractor.request(for: url(source)), source)
        }
    }

    func testBlueskyExportsOwnFullsizeImagesInOrderAndKeepsThumbsForPreview() throws {
        let embed = #"""
        {"$type":"app.bsky.embed.images#view","images":[
          {"fullsize":"https://cdn.bsky.app/img/feed_fullsize/plain/did:plc:test42/one@jpeg",
           "thumb":"https://cdn.bsky.app/img/feed_thumbnail/plain/did:plc:test42/one@jpeg"},
          {"fullsize":"https://cdn.bsky.app/img/feed_fullsize/plain/did:plc:test42/two@jpeg"},
          {"fullsize":"https://cdn.bsky.app/img/feed_fullsize/plain/did:plc:test42/one@jpeg"},
          {"thumb":"https://cdn.bsky.app/img/feed_thumbnail/plain/did:plc:test42/not-fullsize@jpeg"}
        ]}
        """#
        let result = try parsePost(embed)
        XCTAssertEqual(result.map(\.kind), [.image, .image])
        XCTAssertEqual(result.map(\.url.lastPathComponent), ["one@jpeg", "two@jpeg"])
        XCTAssertTrue(try XCTUnwrap(result.first?.previewURL?.path).contains("/feed_thumbnail/"))
        XCTAssertEqual(result.first?.alternatives, [])
        XCTAssertEqual(result.first?.referer?.absoluteString, "https://bsky.app/")
    }

    func testBlueskyAcceptsOwnPublicHLSWithoutFollowingTheQuotedPost() throws {
        let embed = #"""
        {"$type":"app.bsky.embed.recordWithMedia#view",
         "media":{"$type":"app.bsky.embed.video#view",
                  "playlist":"https://video.bsky.app/watch/did:plc:test42/own/playlist.m3u8?tag=signed%2Bvalue",
                  "thumbnail":"https://video.bsky.app/watch/did:plc:test42/own/thumbnail.jpg"},
         "record":{"record":{"embeds":[{"$type":"app.bsky.embed.video#view",
                  "playlist":"https://video.bsky.app/watch/did:plc:other/quoted/playlist.m3u8"}]}}}
        """#
        let result = try parsePost(embed)
        XCTAssertEqual(result.count, 1)
        let video = try XCTUnwrap(result.first)
        XCTAssertEqual(video.kind, .hls)
        XCTAssertTrue(video.url.path.contains("/own/"))
        XCTAssertTrue(video.url.absoluteString.hasSuffix("tag=signed%2Bvalue"))
        XCTAssertEqual(video.previewURL?.lastPathComponent, "thumbnail.jpg")
    }

    func testBlueskyDoesNotUseAvatarsCardsQuotesOrNonPlatformMedia() throws {
        let request = try blueskyRequest()
        for embed in [#"{"$type":"app.bsky.embed.external#view","external":{"thumb":"https://cdn.bsky.app/img/feed_fullsize/image.jpg"}}"#,
                      #"{"$type":"app.bsky.embed.record#view","record":{"embeds":[{"$type":"app.bsky.embed.video#view","playlist":"https://video.bsky.app/watch/quoted/list.m3u8"}]}}"#,
                      #"{"$type":"app.bsky.embed.video#view","playlist":"https://video.bsky.app.invalid.example/watch/list.m3u8","thumbnail":"https://video.bsky.app/watch/cover.jpg"}"#,
                      #"{"$type":"app.bsky.embed.images#view","images":[{"fullsize":"https://cdn.bsky.app/img/avatar/plain/portrait.jpg"}]}"#,
                      "null"] {
            try expectNoMedia("Bluesky", json: postJSON(embed), request: request)
        }
        let media = #"{"$type":"app.bsky.embed.video#view","playlist":"https://video.bsky.app/watch/own/list.m3u8"}"#
        try expectNoMedia("Bluesky", json: postJSON(media, record: "wrongPost"), request: request)
        try expectNoMedia("Bluesky", json: postJSON(media, author: "unrequested.example"), request: request)
        try expectNoMedia("Bluesky", json: #"{"thread":{"$type":"app.bsky.feed.defs#blockedPost","blocked":true}}"#,
                          request: request)
    }

    private func url(_ value: String) -> URL { URL(string: value)! }

    private func blueskyRequest() throws -> URL {
        try XCTUnwrap(PublicPostExtractor.request(for: url("https://bsky.app/profile/author.example/post/sample42")))
    }

    private func postJSON(_ embed: String, record: String = "sample42", author: String = "author.example") -> String {
        """
        {"thread":{"$type":"app.bsky.feed.defs#threadViewPost","post":{
           "uri":"at://did:plc:test42/app.bsky.feed.post/\(record)",
           "author":{"did":"did:plc:test42","handle":"\(author)","avatar":"https://cdn.bsky.app/img/avatar/plain/face.jpg"},
           "embed":\(embed)}}}
        """
    }

    private func parsePost(_ embed: String) throws -> [MediaLink] {
        try XCTUnwrap(PublicPostExtractor.parse(Data(postJSON(embed).utf8), responseURL: blueskyRequest()))
    }

    private func expectNoMedia(_ platform: String, json: String, request: URL) throws {
        XCTAssertThrowsError(try PublicPostExtractor.parse(Data(json.utf8), responseURL: request)) { error in
            guard case LinkError.noMedia(let name) = error else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(name, platform)
        }
    }
}
