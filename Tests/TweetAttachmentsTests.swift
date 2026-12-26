import XCTest
@testable import ToolboxCore

final class TweetAttachmentsTests: XCTestCase {
    func testLegacyGroupsKeepImageOriginalAndOrderMP4Alternatives() throws {
        let data = Data(#"""
        {"code":200,"tweet":{"id":"123","media":{
          "photos":[{"type":"photo","url":"https://pbs.twimg.com/media/a?format=jpg&name=large"}],
          "videos":[
            {"type":"video","url":"https://video.twimg.com/base.mp4","variants":[
              {"content_type":"application/x-mpegURL","url":"https://video.twimg.com/live.m3u8"},
              {"content_type":"video/mp4","bitrate":1200,"url":"https://video.twimg.com/high.mp4"},
              {"content_type":"video/mp4","bitrate":90,"url":"https://video.twimg.com/low.mp4"}
            ]},
            {"type":"animated_gif","url":"https://video.twimg.com/animation.mov",
             "thumbnail_url":"https://pbs.twimg.com/tweet_video_thumb/animation.jpg"}
          ]
        }}}
        """#.utf8)

        let links = try TweetAttachments.parse(data, expectedID: "123", includeQuote: false)

        XCTAssertEqual(links.map(\.kind), [.image, .video, .video])
        XCTAssertEqual(links.map(\.origin), [.original, .original, .original])
        XCTAssertEqual(links[0].url.absoluteString, "https://pbs.twimg.com/media/a?format=jpg&name=orig")
        XCTAssertEqual(links[0].alternatives.map(\.absoluteString), ["https://pbs.twimg.com/media/a?format=jpg&name=large"])
        XCTAssertEqual(links[0].previewURL?.absoluteString, "https://pbs.twimg.com/media/a?format=jpg&name=small")
        XCTAssertEqual(links[1].url.lastPathComponent, "high.mp4")
        XCTAssertEqual(links[1].alternatives.map(\.lastPathComponent), ["low.mp4", "base.mp4"])
        XCTAssertNil(links[1].fallbackPlaylist)
        XCTAssertEqual(links[2].url.lastPathComponent, "animation.mov")
        XCTAssertTrue(links[2].isAnimated)
        XCTAssertEqual(links[2].previewURL?.lastPathComponent, "animation.jpg")
    }

    func testModernFormatsAndDirectQuotePreserveOrderAndProvenance() throws {
        let data = Data(#"""
        {"code":200,"status":{"id":"123","type":"status","media":{"all":[
          {"id":"31","type":"video","url":"https://video.twimg.com/base.mp4","formats":[
            {"container":"m3u8","url":"https://video.twimg.com/play.m3u8"},
            {"container":"mp4","bitrate":100,"url":"https://video.twimg.com/low.mp4"},
            {"container":"mp4","bitrate":2000,"url":"https://video.twimg.com/high.mp4"}
          ],"variants":[
            {"content_type":"video/mp4","bitrate":2000,"url":"https://video.twimg.com/high.mp4"},
            {"content_type":"video/mp4","bitrate":500,"url":"https://video.twimg.com/medium.mp4"}
          ]},
          {"id":"32","type":"photo","url":"https://pbs.twimg.com/media/original.jpg"},
          {"id":"32","type":"photo","url":"https://pbs.twimg.com/media/duplicate-name.jpg"}
        ]},
          "quote":{"id":"456","type":"status","author":{"screen_name":"Quote_3","protected":false},
            "media":{"all":[
              {"type":"photo","url":"https://pbs.twimg.com/media/original.jpg:small"},
              {"type":"gif","url":"https://video.twimg.com/quote.mp4"}
            ]},
            "quote":{"id":"789","media":{"all":[{"type":"photo","url":"https://pbs.twimg.com/media/nested.jpg"}]}}
          }
        },"thread":[{"id":"124","media":{"all":[{"type":"photo","url":"https://pbs.twimg.com/media/thread.jpg"}]}}],
          "replies":[{"id":"125","media":{"all":[{"type":"photo","url":"https://pbs.twimg.com/media/reply.jpg"}]}}]}
        """#.utf8)

        let mainOnly = try TweetAttachments.parse(data, expectedID: "123", includeQuote: false)
        let includingQuote = try TweetAttachments.parse(data, expectedID: "123", includeQuote: true)

        XCTAssertEqual(mainOnly.map(\.url.lastPathComponent), ["high.mp4", "original.jpg"])
        XCTAssertEqual(includingQuote.map(\.url.lastPathComponent), ["high.mp4", "original.jpg", "quote.mp4"])
        XCTAssertEqual(includingQuote.map(\.origin), [.original, .original, .quoted("Quote_3")])
        XCTAssertEqual(includingQuote.first?.alternatives.map(\.lastPathComponent), ["medium.mp4", "low.mp4", "base.mp4"])
        XCTAssertEqual(includingQuote.last?.isAnimated, true)
    }

    func testLegacyQuoteOnlyWorksWithOptInAndOmitsUnsafeHandles() throws {
        for invalid in ["@quoted", "外部", "abcdefghijklmnop", "quoted/user", ""] {
            let quote = ["id": "124", "author": ["screen_name": invalid], "media": photo("quote.jpg")] as [String: Any]
            let response: [String: Any] = ["tweet": ["id": "123", "quote": quote]]

            XCTAssertTrue(try parse(response, includeQuote: false).isEmpty)
            XCTAssertEqual(try parse(response).map(\.origin), [.quoted(nil)])
        }
    }

    func testSkipsPrivateSensitiveUnavailableAndWrongPlatformQuotes() throws {
        let unavailableQuotes: [[String: Any]] = [
            ["type": "tombstone", "reason": "deleted"],
            ["author": ["protected": true]],
            ["possibly_sensitive": true],
            ["provider": "bluesky"],
            ["id": "123"]
        ]
        for metadata in unavailableQuotes {
            let quote = ["id": "124", "media": photo("quote.jpg")].merging(metadata) { _, new in new }
            let post: [String: Any] = ["id": "123", "media": photo("main.jpg"), "possibly_sensitive": true, "quote": quote]
            XCTAssertEqual(try parse(["status": post]).map(\.url.lastPathComponent), ["main.jpg"])
        }
    }

    func testIDMismatchRequiresExplicitRepostEvidenceAndMatchingPermalink() throws {
        let original: [String: Any] = ["id": "124", "url": "https://x.com/owner/status/124", "media": photo("main.jpg"),
                                       "author": ["screen_name": "owner"]]
        XCTAssertThrowsError(try parse(["status": original]))

        var repost = original
        repost["reposted_by"] = ["id": "777", "screen_name": "reposter"]
        XCTAssertEqual(try parse(["status": repost]).map(\.origin), [.reposted("owner")])

        for invalidURL in ["https://x.com/owner/status/123", "https://x.com.example.org/owner/status/124"] {
            repost["url"] = invalidURL
            XCTAssertThrowsError(try parse(["status": repost]))
        }
        repost["url"] = original["url"]
        repost["reposted_by"] = ["id": "777", "screen_name": "@reposter"]
        XCTAssertThrowsError(try parse(["status": repost]))
    }

    func testUnavailableFocalPostCannotFallThroughToLegacyPayload() throws {
        let old: [String: Any] = ["id": "123", "media": photo("old.jpg")]
        for unavailable: Any in [NSNull(), ["id": "123", "type": "tombstone", "media": photo("old.jpg")],
                                 ["id": "123", "author": ["protected": true], "media": photo("old.jpg")]] {
            XCTAssertThrowsError(try parse(["status": unavailable, "tweet": old]))
        }
        XCTAssertThrowsError(try parse(["code": 401, "tweet": old])) { error in
            guard case LinkError.http(401) = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertThrowsError(try parse(["tweet": ["media": photo("wrong.jpg")]]))
        XCTAssertThrowsError(try parse(["tweet": ["id": 123, "media": photo("wrong.jpg")]]))
    }

    func testRejectsNonAttachmentURLsAndKeepsCoverOnlyAsPreview() throws {
        let data = Data(#"""
        {"status":{"id":"123","media":{"all":[
          {"type":"photo","url":"https://pbs.twimg.com/profile_images/avatar.jpg"},
          {"type":"photo","url":"https://pbs.twimg.com/media/not-image.mp4"},
          {"type":"photo","url":"https://pbs.twimg.com.example.org/media/not-original.jpg"},
          {"type":"video","url":"https://video.twimg.com.example.org/spoof.mp4"},
          {"type":"video","url":"https://pbs.twimg.com/media/thumb.jpg","thumbnail_url":"https://pbs.twimg.com/media/thumb.jpg"},
          {"type":"video","url":"https://video.twimg.com/only.m3u8","formats":[
            {"container":"mp4","url":"https://video.twimg.com/spoof.jpg"}
          ]},
          {"type":"mosaic_photo","url":"https://pbs.twimg.com/media/mosaic.jpg"},
          {"type":"video","url":"https://video.twimg.com/legit.mp4",
           "thumbnail_url":"https://pbs.twimg.com/amplify_video_thumb/legit.jpg"}
        ]}}}
        """#.utf8)

        let links = try TweetAttachments.parse(data, expectedID: "123", includeQuote: true)

        XCTAssertEqual(links.map(\.url.lastPathComponent), ["legit.mp4"])
        XCTAssertEqual(links.first?.previewURL?.lastPathComponent, "legit.jpg")
        XCTAssertEqual(links.first?.alternatives, [])
    }

    private func parse(_ response: [String: Any], includeQuote: Bool = true) throws -> [MediaLink] {
        try TweetAttachments.parse(JSONSerialization.data(withJSONObject: response), expectedID: "123", includeQuote: includeQuote)
    }

    private func photo(_ file: String) -> [String: [[String: String]]] {
        ["all": [["type": "photo", "url": "https://pbs.twimg.com/media/" + file]]]
    }
}
