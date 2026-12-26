import XCTest
@testable import ToolboxCore

final class MediaSourceRoutingTests: XCTestCase {
    private let post = "https://x.com/author/status/123?share=private"
    private let quoted = Data(#"""
        {"code":200,"status":{"type":"status","id":"123",
          "quote":{"type":"status","id":"456","author":{"screen_name":"field_notes"},
            "media":{"all":[
              {"type":"photo","url":"https://pbs.twimg.com/media/photo.jpg"},
              {"type":"video","url":"https://video.twimg.com/clip.mp4"}
            ]}}}}
        """#.utf8)
    private let commons = "https://commons.wikimedia.org/wiki/File:Orbit.png"
    private let original = "https://upload.wikimedia.org/wikipedia/commons/a/ab/Orbit.png"
    private let thumb = "https://thumb.wikimedia.org/wikipedia/commons/thumb/a/ab/Orbit.png/320px-Orbit.png"

    func testPostLinksDiscloseOnlyNumericIDAndLimitTheAPIToOnePost() throws {
        for path in ["x.com/author/status/42/photo/1", "x.com/i/web/status/42", "twitter.com/author/statuses/42",
                     "fixupx.com/author/status/42", "fxtwitter.com/author/status/42", "vxtwitter.com/author/status/42",
                     "api.fxtwitter.com/2/status/42"] {
            let share = try ShareURL.extract("https://\(path)?token=local#private")
            XCTAssertEqual(ShareURL.requestURL(for: share).absoluteString, "https://api.fxtwitter.com/2/status/42")
        }
        let legacy = try ShareURL.extract("https://api.fxtwitter.com/status/42?token=local")
        XCTAssertEqual(ShareURL.requestURL(for: legacy).absoluteString, "https://api.fxtwitter.com/status/42")
        for invalid in ["x.com/not_a_post", "x.com/a/status/12abc", "x.com/a/status/１２３",
                        "api.fxtwitter.com/2/status/42/quotes", "x.com.invalid/a/status/42"] {
            XCTAssertNil(ShareURL.xPostID(try ShareURL.extract("https://" + invalid)))
        }
    }

    func testQuoteRequiresExplicitPickerAndNeverFeedsAutomaticNotes() async throws {
        let fetch: MediaResolver.Fetch = { url, referer, destination in
            XCTAssertNil(referer)
            XCTAssertNil(destination)
            XCTAssertEqual(url.absoluteString, "https://api.fxtwitter.com/2/status/123")
            return .page(self.quoted)
        }
        do {
            _ = try await MediaResolver.resolve(post, fetch: fetch)
            XCTFail("Text-only post supplied an unrelated attachment to automatic transcription")
        } catch LinkError.noMedia("X") {}
        let items = try await MediaResolver.resolve(post, includeQuote: true, fetch: fetch)
        XCTAssertEqual(items.map(\.kind), [.image, .video])
        XCTAssertEqual(items.map(\.origin), [.quoted("field_notes"), .quoted("field_notes")])
        XCTAssertTrue(items.allSatisfy(\.origin.isQuote))
        XCTAssertEqual(items.first?.url.query, "name=orig")
        XCTAssertEqual(items.first?.previewURL?.query, "name=small")
    }

    func testQuoteSelectionDownloadsOnlyItsOwnOriginalAfterBothPreviews() async throws {
        let reply = Data(#"""
            {"status":{"id":"123","media":{"all":[
              {"type":"photo","url":"https://pbs.twimg.com/media/first.png"}
            ]},"quote":{"id":"124","author":{"screen_name":"coast"},"media":{"all":[
              {"type":"photo","url":"https://pbs.twimg.com/media/second.png"}
            ]}}}}
            """#.utf8)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let small = try Data(contentsOf: root.appendingPathComponent("Docs/MediaCheck/orbit.jpg"))
        let full = try Data(contentsOf: root.appendingPathComponent("Docs/MediaCheck/orbit.png"))
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        var requests: [String] = []
        let fetch: MediaResolver.Fetch = { url, _, destination in
            if url.absoluteString == "https://api.fxtwitter.com/2/status/123" { return .page(reply) }
            XCTAssertEqual(url.host, "pbs.twimg.com")
            requests.append(url.lastPathComponent + "?" + (url.query ?? ""))
            if url.query == "name=small" {
                XCTAssertNil(destination)
                return .page(small)
            }
            guard let destination, url.path == "/media/second.png", url.query == "name=orig" else {
                throw LinkError.invalidFile
            }
            try full.write(to: destination)
            return .media(try XCTUnwrap(MediaFormat.detect(full)))
        }
        let items = try await MediaResolver.resolve(post, includeQuote: true, fetch: fetch)
        XCTAssertEqual(items.map(\.origin), [.original, .quoted("coast")])
        for item in items {
            let preview = try await MediaResolver.previewData(item, fetch: fetch)
            XCTAssertEqual(preview, small)
        }
        let selected = try XCTUnwrap(items.first(where: { $0.origin.isQuote }))
        let local = try await MediaResolver.download(selected, to: folder, index: 2, fetch: fetch)
        XCTAssertEqual(try Data(contentsOf: local), full)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), [local.lastPathComponent])
        XCTAssertEqual(requests, ["first.png?name=small", "second.png?name=small", "second.png?name=orig"])
    }

    func testRedirectCannotChangeBoundPostOrFileBeforeFetch() async throws {
        for (source, substitute) in [
            (post, "https://twitter.com/someone/status/999"),
            (post, "https://api.fxtwitter.com/2/status/999"),
            (post, "https://pbs.twimg.com/profile_images/avatar.jpg"),
            (post, "https://example.org/share"),
            ("https://mastodon.social/@maker/123", "https://mastodon.social/@other/456"),
            (commons, "https://commons.wikimedia.org/wiki/File:Other.png"),
            (commons, "https://upload.wikimedia.org/wikipedia/commons/a/ab/Other.png")
        ] {
            var calls = 0
            do {
                _ = try await MediaResolver.resolve(source) { _, _, _ in
                    calls += 1
                    return .redirect(try XCTUnwrap(URL(string: substitute)))
                }
                XCTFail("Resolved a different item")
            } catch LinkError.redirect {} catch LinkError.noMedia {}
            XCTAssertEqual(calls, 1, substitute)
        }
    }

    func testProfileSearchAndCategoriesNeverOpenGenericPreview() async throws {
        for address in ["https://x.com/author", "https://api.fxtwitter.com/2/conversation/123",
                        "https://mastodon.social/@maker",
                        "https://commons.wikimedia.org/wiki/Category:Optics",
                        "https://commons.wikimedia.org/wiki/File:Orbit.png%7CFile:Other.png"] {
            do {
                _ = try await MediaResolver.resolve(address) { _, _, _ in
                    XCTFail("The app should not request a profile, timeline or file category.")
                    return .page(Data())
                }
                XCTFail("Unexpected attachment")
            } catch LinkError.noMedia {}
        }
    }

    func testMastodonAnimationKeepsPreviewSeparateAndDoesNotOfferTranscription() async throws {
        let payload = Data(#"""
            {"id":"123","url":"https://mastodon.social/@maker/123",
             "uri":"https://mastodon.social/users/maker/statuses/123",
             "visibility":"public","sensitive":false,"reblog":null,
             "media_attachments":[{"id":"345","type":"gifv","remote_url":null,
               "url":"https://files.mastodon.social/media_attachments/files/000/000/345/original/orbit.mp4",
               "preview_url":"https://files.mastodon.social/media_attachments/files/000/000/345/small/still.png"}]}
            """#.utf8)
        let items = try await MediaResolver.resolve("https://mastodon.social/@maker/123?share=private") { request, origin, destination in
            XCTAssertEqual(request.absoluteString, "https://mastodon.social/api/v1/statuses/123")
            XCTAssertNil(origin)
            XCTAssertNil(destination)
            return .page(payload)
        }
        let clip = try XCTUnwrap(items.first)
        XCTAssertTrue(clip.isAnimated)
        XCTAssertEqual(clip.url.lastPathComponent, "orbit.mp4")
        XCTAssertEqual(clip.previewURL?.lastPathComponent, "still.png")
        XCTAssertTrue(clip.alternatives.isEmpty)
        XCTAssertFalse(clip.canTranscribe)
        let actions = DownloadAction.choices(for: items, hasTransportStream: false)
        XCTAssertTrue(actions.contains(.gif))
        XCTAssertFalse(actions.contains(.transcribe))
        XCTAssertFalse(actions.contains(.audio))
    }

    func testResolutionFallsBackToNextBitrateOfTheSameAttachment() async throws {
        let response = Data(#"""
            {"status":{"id":"123","media":{"all":[
              {"type":"video","thumbnail_url":"https://pbs.twimg.com/media/still.png","formats":[
                {"container":"mp4","bitrate":2200,"url":"https://video.twimg.com/720.mp4"},
                {"container":"mp4","bitrate":6400,"url":"https://video.twimg.com/1080.mp4"},
                {"container":"m3u8","url":"https://video.twimg.com/special.m3u8"}]},
              {"type":"video","url":"https://video.twimg.com/other.mp4"}
            ]}}}
            """#.utf8)
        let items = try await MediaResolver.resolve(post) { _, _, _ in .page(response) }
        let item = try XCTUnwrap(items.first)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let clip = try Data(contentsOf: root.appendingPathComponent("UITests/Video/ITBCaptions.mp4"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var requested = [String]()
        let copy = try await MediaResolver.download(item, to: directory, index: 1) { url, _, target in
            requested.append(url.lastPathComponent)
            if url.lastPathComponent == "1080.mp4" { throw LinkError.http(410) }
            try clip.write(to: XCTUnwrap(target))
            return .media(try XCTUnwrap(MediaFormat.detect(clip)))
        }
        XCTAssertEqual(requested, ["1080.mp4", "720.mp4"])
        XCTAssertEqual(try Data(contentsOf: copy), clip)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [copy.lastPathComponent])
    }

    func testMixedUnicodeAndEscapedSpacesPreserveOneFileTitleAndPlusSign() throws {
        for text in [
            "https://commons.wikimedia.org/wiki/File:透明%20玻璃%2B1.png",
            "分享 https://commons.m.wikimedia.org/wiki/File:透明%20玻璃%2B1.png，查看图片",
            "https://commons.wikimedia.org/wiki/File:%E9%80%8F%E6%98%8E%20%E7%8E%BB%E7%92%83%2B1.png"
        ] {
            let url = try ShareURL.extract(text)
            let request = try XCTUnwrap(CommonsExtractor.request(for: url))
            let items = URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first { $0.name == "titles" }?.value, "File:透明_玻璃+1.png")
            XCTAssertFalse(request.absoluteString.contains("%2520"))
        }
    }

    func testCommonsPageResolvesOnlyOriginalAndMatchingThumbnail() async throws {
        let payload = Data("""
            {"query":{"pages":[{"ns":6,"imagerepository":"local","title":"File:Orbit.png",
             "imageinfo":[{"mime":"image/png","size":100,"url":"\(original)?utm_content=original",
             "thumburl":"\(thumb)?utm_content=preview"}]}]}}
            """.utf8)
        let items = try await MediaResolver.resolve(commons + "?utm_source=private") { url, referer, target in
            XCTAssertNil(referer)
            XCTAssertNil(target)
            XCTAssertEqual(url.host, "commons.wikimedia.org")
            XCTAssertEqual(url.path, "/w/api.php")
            XCTAssertFalse(url.absoluteString.contains("private"))
            return .page(payload)
        }
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(item.url.absoluteString, original)
        XCTAssertEqual(item.previewURL?.absoluteString, thumb)
        XCTAssertEqual(item.originalBytes, 100)
        XCTAssertEqual(item.alternatives, [])
        XCTAssertNil(item.referer)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var attempts = 0
        do {
            _ = try await MediaResolver.download(item, to: directory, index: 1) { url, _, _ in
                attempts += 1
                XCTAssertEqual(url.absoluteString, self.original)
                throw LinkError.http(404)
            }
            XCTFail("A missing original must never be replaced with a thumbnail")
        } catch LinkError.http(404) {}
        XCTAssertEqual(attempts, 1)
    }

    func testOriginalAssetRedirectCannotSaveASmallerPreviewOrDifferentAttachment() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        for (source, replacement) in [
            (original, thumb),
            ("https://i.pinimg.com/originals/a/b/photo.jpg", "https://i.pinimg.com/474x/a/b/photo.jpg"),
            ("https://cdn.bsky.app/img/feed_fullsize/plain/did:plc:one/ref@jpeg",
             "https://cdn.bsky.app/img/feed_thumbnail/plain/did:plc:one/ref@jpeg"),
            ("https://pbs.twimg.com/media/one.jpg", "https://pbs.twimg.com/media/other.jpg"),
            ("https://files.mastodon.social/media_attachments/files/01/original/ref.jpg",
             "https://files.mastodon.social/media_attachments/files/01/small/ref.jpg")
        ] {
            let link = MediaLink(url: try XCTUnwrap(URL(string: source)), kind: .image, referer: nil)
            var attempts = 0
            do {
                _ = try await MediaResolver.download(link, to: folder, index: 1) { _,_,_ in
                    attempts += 1
                    return .redirect(try XCTUnwrap(URL(string: replacement)))
                }
                XCTFail("Substituted image accepted")
            } catch LinkError.invalidFile {} catch LinkError.previewOnly {}
            XCTAssertEqual(attempts, 1)
        }
        XCTAssertTrue(try files.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testPinterestAndBlueskyPreviewURLsCanLoadOnlyAsPreviews() async throws {
        for address in [
            "https://i.pinimg.com/236x/a/b/pin.png",
            "https://i.pinimg.com/474x/a/b/pin.png",
            "https://i.pinimg.com/736x/a/b/pin.png",
            "https://cdn.bsky.app/img/feed_thumbnail/plain/did:plc:one/ref@jpeg"
        ] {
            let link = try XCTUnwrap(URL(string: address))
            do {
                _ = try await MediaResolver.resolve(address) { _, _, _ in
                    XCTFail("Should reject a known thumbnail before requesting it")
                    return .media(.init(kind: .image, ext: "jpg"))
                }
                XCTFail("Offered a preview for saving")
            } catch LinkError.previewOnly {}
            let (_, final) = try await MediaResolver.follow(link, preview: true) { url, _, _ in
                XCTAssertEqual(url, link)
                return .media(.init(kind: .image, ext: "jpg"))
            }
            XCTAssertEqual(final, link)
        }
    }

    func testPreviewPathsStayBoundToTheirSource() throws {
        for address in [
            "https://i.pinimg.com/originals/474x/pin.jpg",
            "https://cdn.bsky.app/img/feed_fullsize/plain/did:plc:one/ref@jpeg",
            "https://cdn.bsky.app.example/img/feed_thumbnail/real-product.png",
            "https://img.example.com/736x/photo.jpg",
            "https://pinimg.com.example/474x/photo.jpg",
            "https://v1.pinimg.com/videos/474x/clip.mp4"
        ] {
            XCTAssertFalse(ShareURL.isPreviewOnly(try XCTUnwrap(URL(string: address))), address)
        }
    }

    func testCDNThumbnailOnlyURLsAreNotOfferedAsOriginals() async throws {
        for link in [thumb, thumb.replacingOccurrences(of: "thumb.wikimedia.org", with: "upload.wikimedia.org"),
                     "https://files.mastodon.social/media_attachments/files/000/000/123/small/cover.png"] {
            do {
                _ = try await MediaResolver.resolve(link) { _, _, _ in
                    XCTFail("Do not probe known thumbnails for export.")
                    return .media(.init(kind: .image, ext: "png"))
                }
                XCTFail("The download would have saved a thumbnail as an original.")
            } catch LinkError.previewOnly {}
        }
    }

    func testOriginalLengthMismatchRejectsEvenACompleteDecodableImage() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Docs/MediaCheck/orbit.png"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try XCTUnwrap(URL(string: original))
        let save: MediaResolver.Fetch = { _, _, destination in
            try data.write(to: XCTUnwrap(destination))
            return .media(try XCTUnwrap(MediaFormat.detect(data)))
        }
        let wrong = MediaLink(url: source, kind: .image, referer: nil, originalBytes: data.count + 1)
        do {
            _ = try await MediaResolver.download(wrong, to: folder, index: 1, fetch: save)
            XCTFail("Original size was ignored")
        } catch LinkError.invalidFile {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        let exact = MediaLink(url: source, kind: .image, referer: nil, originalBytes: data.count)
        let copy = try await MediaResolver.download(exact, to: folder, index: 1, fetch: save)
        XCTAssertEqual(try Data(contentsOf: copy), data)
    }

    func testWikimediaRequestsIdentifyTheAppButDoNotDiscloseTheDocumentName() throws {
        for host in ["commons.wikimedia.org", "upload.wikimedia.org", "thumb.wikimedia.org"] {
            let agent = MediaTransfer.userAgent(for: try ShareURL.extract("https://\(host)/wiki/File:Secret.jpg"))
            XCTAssertTrue(agent.hasPrefix("iToolbox/"))
            XCTAssertTrue(agent.contains("https://github.com/2718056795-tech/iToolbox"))
            XCTAssertFalse(agent.contains("Secret"))
        }
        let thirdParty = try ShareURL.extract("https://wikimedia.org.example.com/")
        XCTAssertFalse(MediaTransfer.userAgent(for: thirdParty).contains("iToolbox"))
    }
}
