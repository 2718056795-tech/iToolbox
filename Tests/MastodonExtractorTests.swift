import Foundation
import XCTest
@testable import ToolboxCore

final class MastodonExtractorTests: XCTestCase {
    private let imagePost = "113396674465998196"
    private let imageID = "113396674411471586"
    private let videoPost = "113514552341290968"
    private let videoID = "113514547864480208"
    private let gifPost = "116727631486438226"
    private let gifID = "116727625243871667"

    func testOfficialPostAndEmbedPathsMapToOneAnonymousRequest() throws {
        for page in [
            "https://mastodon.social/@Ch0wW/\(imagePost)?tracking=drop#fragment",
            "https://mastodon.social/@Ch0wW/\(imagePost)/embed",
            "https://mastodon.social/%40Ch0wW/\(imagePost)",
            "https://mastodon.social/users/Ch0wW/statuses/\(imagePost)",
            "https://mastodon.social/users/Ch0wW/statuses/\(imagePost)/embed/"
        ] {
            XCTAssertEqual(MastodonExtractor.request(for: try XCTUnwrap(URL(string: page))), api(imagePost), page)
        }
    }

    func testRejectsForeignInstancesProfilesAndNoncanonicalPostPaths() throws {
        for page in [
            "https://mastodon.social.example/@sample/\(imagePost)",
            "https://otherserver.example/@sample/\(imagePost)",
            "https://reader@mastodon.social/@sample/\(imagePost)",
            "https://mastodon.social:444/@sample/\(imagePost)",
            "https://mastodon.social/@sample@remote.example/\(imagePost)",
            "https://mastodon.social/@sample%40remote/\(imagePost)",
            "https://mastodon.social/@sample%2F\(imagePost)",
            "https://mastodon.social/@sample",
            "https://mastodon.social/@sample/media",
            "https://mastodon.social/@sample//\(imagePost)",
            "https://mastodon.social/@sample/\(imagePost)/replies",
            "https://mastodon.social/@sample/0\(imagePost)",
            "https://mastodon.social/tags/images"
        ] {
            XCTAssertNil(MastodonExtractor.request(for: try XCTUnwrap(URL(string: page))), page)
        }
    }

    // These post and attachment IDs mirror the public JPEG, MP4 and gifv API
    // responses. The filenames are local test values.
    func testKeepsOriginalImagesInPostOrderWithIndependentPreviews() throws {
        let ids = [imageID, "113396674406458095", "113396674408268623"]
        let originals = ids.map { assetURL(id: $0, file: "sample.jpeg") }
        let previews = ids.map { assetURL(id: $0, style: "small", file: "sample.jpeg") }
        let attachments = zip(ids, zip(originals, previews)).map { id, assets in
            ["id": id, "type": "image", "url": assets.0 + "?tracking=drop",
             "preview_url": assets.1 + "?cache=1", "remote_url": NSNull()] as [String: Any]
        }
        let status = post(id: imagePost, username: "Ch0wW", attachments: attachments + [attachments[0]])
        let links = try parse(status, id: imagePost)
        XCTAssertEqual(links.map(\.url.absoluteString), originals)
        XCTAssertEqual(links.compactMap(\.previewURL?.absoluteString), previews)
        XCTAssertTrue(links.allSatisfy {
            $0.kind == .image && $0.origin == .original && !$0.isAnimated && $0.referer == nil && $0.alternatives.isEmpty
        })
    }

    func testAllowsLocalVideosAndMarksOnlyGifvAsAnimation() throws {
        for (postID, attachmentID, type, animated) in [
            (videoPost, videoID, "video", false),
            (gifPost, gifID, "gifv", true)
        ] {
            let original = assetURL(id: attachmentID, file: "sample.mp4")
            let preview = assetURL(id: attachmentID, style: "small", file: "poster.png")
            let status = post(id: postID, attachments: [
                ["id": attachmentID, "type": type, "url": original, "preview_url": preview]
            ])
            let links = try parse(status, id: postID)
            let link = try XCTUnwrap(links.first)
            XCTAssertEqual(links.count, 1)
            XCTAssertEqual(link.kind, .video)
            XCTAssertEqual(link.url.absoluteString, original)
            XCTAssertEqual(link.previewURL?.absoluteString, preview)
            XCTAssertEqual(link.isAnimated, animated)
            XCTAssertEqual(link.canTranscribe, !animated)
            XCTAssertEqual(link.origin, .original)
        }
    }

    func testRejectsAnotherPostFederatedStatusesBoostsAndSensitiveContent() throws {
        let attachment = imageAttachment()
        let original = post(id: imagePost, attachments: [attachment])
        let invalid: [(String, Any)] = [
            ("id", videoPost),
            ("url", "https://mastodon.social/@sample/\(videoPost)"),
            ("uri", "https://mastodon.social/users/sample/statuses/\(videoPost)"),
            ("url", "https://foreign.example/@sample/\(imagePost)"),
            ("uri", "https://foreign.example/users/sample/statuses/\(imagePost)"),
            ("url", "https://mastodon.social/@sample@foreign.example/\(imagePost)"),
            ("url", "https://mastodon.social/@other/\(imagePost)"),
            ("visibility", "unlisted"),
            ("visibility", "private"),
            ("visibility", "direct"),
            ("sensitive", true),
            ("reblog", ["id": videoPost, "media_attachments": [attachment]])
        ]
        for (field, value) in invalid {
            var status = original
            status[field] = value
            XCTAssertThrowsError(try parse(status, id: imagePost), field)
        }
    }

    func testSkipsUnsupportedMediaInvalidOriginalPathsAndRemoteAttachments() throws {
        let original = imageAttachment()
        for (field, value) in [
            ("type", "audio"),
            ("type", "video"),
            ("id", videoID),
            ("remote_url", "https://other.example/image.jpg"),
            ("url", "https://files.mastodon.social.example/media_attachments/files/image.jpg"),
            ("url", assetURL(id: imageID, style: "small", file: "sample.jpeg")),
            ("url", assetURL(id: imageID, file: "%2Fsample.jpeg")),
            ("url", assetURL(id: imageID, file: "sample.svg")),
            ("url", "https://files.mastodon.social/accounts/avatars/000/001/002/original/avatar.png")
        ] {
            var attachment = original
            attachment[field] = value
            XCTAssertThrowsError(try parse(post(id: imagePost, attachments: [attachment]), id: imagePost), value)
        }
        var remote = original
        remote["remote_url"] = "https://other.example/image.jpg"
        let file = try XCTUnwrap(original["url"])
        let links = try parse(post(id: imagePost, attachments: [remote, original]), id: imagePost)
        XCTAssertEqual(links.map(\.url.absoluteString), [file])
    }

    func testAnUnrelatedPreviewDoesNotReplaceOrBlockTheOriginal() throws {
        let original = imageAttachment()
        for thumbnail in [
            assetURL(id: videoID, style: "small", file: "sample.jpg"),
            assetURL(id: imageID, file: "sample.jpg"),
            assetURL(id: imageID, style: "small", file: "sample.mp4"),
            "https://third-party.example/sample.jpg"
        ] {
            var attachment = original
            attachment["preview_url"] = thumbnail
            let status = post(id: imagePost, attachments: [attachment])
            let links = try parse(status, id: imagePost)
            XCTAssertEqual(links.first?.url.absoluteString, original["url"])
            XCTAssertNil(links.first?.previewURL)
            XCTAssertTrue(links.first?.alternatives.isEmpty == true)
        }
    }

    func testDoesNotUseCardsAvatarsOrQuoteAttachmentsAsPostMedia() throws {
        let photo = imageAttachment()
        var status = post(id: imagePost, attachments: [])
        status["card"] = ["image": photo["url"]]
        status["account"] = ["avatar": photo["url"]]
        status["quote"] = ["quoted_status": post(id: videoPost, attachments: [photo])]
        XCTAssertThrowsError(try parse(status, id: imagePost))
    }

    func testOnlyTheAnonymousSingleStatusAPIIsHandled() throws {
        let body = Data(#"{"error":"Record not found"}"#.utf8)
        for address in [
            "https://mastodon.social/api/v1/statuses",
            "https://mastodon.social/api/v1/statuses/\(imagePost)/context",
            "https://mastodon.social/@sample/\(imagePost)",
            "https://example.com/api/v1/statuses/\(imagePost)"
        ] {
            XCTAssertNil(try MastodonExtractor.parse(body, responseURL: XCTUnwrap(URL(string: address))))
        }
        XCTAssertThrowsError(try MastodonExtractor.parse(body, responseURL: api(imagePost)))
        let status = post(id: imagePost, attachments: [imageAttachment()])
        let data = try JSONSerialization.data(withJSONObject: status)
        let withQuery = try XCTUnwrap(URL(string: api(imagePost).absoluteString + "?id=" + videoPost))
        XCTAssertThrowsError(try MastodonExtractor.parse(data, responseURL: withQuery))
    }

    private func api(_ id: String) -> URL {
        URL(string: "https://mastodon.social/api/v1/statuses/" + id)!
    }

    private func post(id: String, username: String = "sample", attachments: [[String: Any]]) -> [String: Any] {
        [
            "id": id, "uri": "https://mastodon.social/users/\(username)/statuses/\(id)",
            "url": "https://mastodon.social/@\(username)/\(id)", "reblog": NSNull(),
            "visibility": "public", "sensitive": false, "media_attachments": attachments
        ]
    }

    private func imageAttachment() -> [String: String] {
        ["id": imageID, "type": "image", "url": assetURL(id: imageID, file: "sample.jpg")]
    }

    private func assetURL(id: String, style: String = "original", file: String) -> String {
        let digits = Array(id)
        let path = stride(from: 0, to: digits.count, by: 3)
            .map { String(digits[$0..<min($0 + 3, digits.count)]) }.joined(separator: "/")
        return "https://files.mastodon.social/media_attachments/files/\(path)/\(style)/\(file)"
    }

    private func parse(_ status: [String: Any], id: String) throws -> [MediaLink] {
        let data = try JSONSerialization.data(withJSONObject: status)
        let result = try MastodonExtractor.parse(data, responseURL: api(id))
        return try XCTUnwrap(result)
    }
}
