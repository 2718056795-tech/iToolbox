import XCTest
@testable import ToolboxCore

final class OriginalDownloadTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    private let clean = URL(string: "https://sns-img-qc.xhscdn.com/original")!
    private let preview = URL(string: "https://sns-webpic-qc.xhscdn.com/original!rnh5jpg")!

    func testPreviewIsIndependentAndNeverSavedOnFallback() async throws {
        let backup = URL(string: "https://ci.xiaohongshu.com/original")!
        let item = MediaLink(url: clean, kind: .image, referer: nil, alternatives: [backup], previewURL: preview)
        let bytes = try await MediaResolver.previewData(item) { url, _, file in
            XCTAssertEqual(url, self.preview)
            XCTAssertNil(file)
            return .page(self.png)
        }
        XCTAssertEqual(bytes, png)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        var requests = [URL]()
        let file = try await MediaResolver.download(item, to: dir, index: 1) { url, _, file in
            requests.append(url)
            if url == self.clean { return .redirect(self.preview) }
            XCTAssertEqual(url, backup)
            try self.png.write(to: XCTUnwrap(file))
            return .media(try XCTUnwrap(MediaFormat.detect(self.png)))
        }
        XCTAssertEqual(requests, [clean, backup])
        XCTAssertEqual(try Data(contentsOf: file), png)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [file.lastPathComponent])
    }

    func testNoFallbackWhenOnlyRedirectIsWatermarked() async throws {
        let item = MediaLink(url: clean, kind: .image, referer: nil)
        let plainPreview = preview.deletingLastPathComponent().appendingPathComponent(clean.lastPathComponent)
        for redirect in [preview, plainPreview] {
            do {
                _ = try await MediaResolver.download(item, to: FileManager.default.temporaryDirectory, index: 1) { url, _, _ in
                    XCTAssertEqual(url, self.clean)
                    return .redirect(redirect)
                }
                XCTFail("A preview must never be exported")
            } catch LinkError.watermarked {}
        }
    }

    func testDirectVideoStartsAtPlaybackEndpoint() async throws {
        let items = try await MediaResolver.resolve("https://aweme.snssdk.com/aweme/v1/playwm/?video_id=test") { url,_,_ in
            XCTAssertEqual(url.lastPathComponent, "play")
            return .media(.init(kind: .video, ext: "mp4"))
        }
        XCTAssertTrue(items.allSatisfy { !ChineseMediaParser.isWatermarked($0.url) })
    }

    func testOriginalXPhotoAndPreviewSizesAreSeparate() async throws {
        let media = try await MediaResolver.resolve("https://x.com/i/status/42") { _, _, _ in
            .page(Data(#"{"tweet":{"id":"42","media":{"all":[{"type":"photo","url":"https://pbs.twimg.com/media/post?format=jpg&name=large"}]}}}"#.utf8))
        }
        let item = try XCTUnwrap(media.first)
        XCTAssertEqual(item.url.query, "format=jpg&name=orig")
        XCTAssertEqual(item.previewURL?.query, "format=jpg&name=small")
        XCTAssertTrue(item.alternatives.isEmpty)
        do {
            _ = try await MediaResolver.download(item, to: FileManager.default.temporaryDirectory, index: 1) { url, _, _ in
                XCTAssertEqual(url, item.url)
                throw LinkError.http(404)
            }
            XCTFail("A resized image must not be saved when the original is unavailable")
        } catch LinkError.http(404) {}
    }

    func testXPhotoWithoutASizeRetainsItsSourceAsFallback() async throws {
        let media = try await MediaResolver.resolve("https://x.com/i/status/42") { _, _, _ in
            .page(Data(#"{"tweet":{"id":"42","media":{"all":[{"type":"photo","url":"https://pbs.twimg.com/media/post.png"}]}}}"#.utf8))
        }
        let item = try XCTUnwrap(media.first)
        let source = try XCTUnwrap(URL(string: "https://pbs.twimg.com/media/post.png"))
        XCTAssertEqual(item.alternatives, [source])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        var requests = [URL]()
        let file = try await MediaResolver.download(item, to: folder, index: 1) { url, _, output in
            requests.append(url)
            if url == item.url { throw LinkError.http(404) }
            XCTAssertEqual(url, source)
            try self.png.write(to: XCTUnwrap(output))
            return .media(try XCTUnwrap(MediaFormat.detect(self.png)))
        }
        XCTAssertEqual(requests, [item.url, source])
        XCTAssertEqual(try Data(contentsOf: file), png)
    }

    func testDirectRedPreviewRetainsAllPublicSourcesAndUsesOnlyPreviewForGrid() async throws {
        let items = try await MediaResolver.resolve(preview.absoluteString) { _, _, _ in
            XCTFail("A direct preview should not depend on the first source host")
            throw LinkError.http(404)
        }
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.previewURL, preview)
        XCTAssertEqual(item.url.host, "sns-img-bd.xhscdn.com")
        XCTAssertEqual(item.alternatives.map(\.host), ["sns-img-qc.xhscdn.com", "ci.xiaohongshu.com"])
        XCTAssertFalse(item.alternatives.contains(preview))
        let bytes = try await MediaResolver.previewData(item) { url, _, _ in
            XCTAssertEqual(url, self.preview)
            return .page(self.png)
        }
        XCTAssertEqual(bytes, png)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = try await MediaResolver.download(item, to: dir, index: 1) { url, _, output in
            if url == item.url { throw LinkError.http(404) }
            XCTAssertEqual(url, self.clean)
            try self.png.write(to: XCTUnwrap(output))
            return .media(try XCTUnwrap(MediaFormat.detect(self.png)))
        }
        XCTAssertEqual(try Data(contentsOf: file), png)
    }

    func testDirectXThumbnailNeverBecomesExportAlternative() async throws {
        for suffix in ["?format=jpg&name=small", "?name=thumb", ".jpg:small", ".jpg:thumb",
                       ".jpg:medium", "?name=360x360", "?name=medium", "?NAME=120x120",
                       ".jpg:large", "?name=large", "?NAME=LaRgE", "?name=4096x4096"] {
            let url = try XCTUnwrap(URL(string: "https://pbs.twimg.com/media/example" + suffix))
            let items = try await MediaResolver.resolve(url.absoluteString) { _, _, _ in
                XCTFail("Do not probe a thumbnail as an export")
                throw LinkError.invalidFile
            }
            let item = try XCTUnwrap(items.first)
            XCTAssertEqual(item.previewURL, url)
            XCTAssertTrue(item.alternatives.isEmpty)
            XCTAssertTrue(item.url.query?.contains("name=orig") == true)
            do {
                _ = try await MediaResolver.download(item, to: FileManager.default.temporaryDirectory, index: 1) { target, _, _ in
                    XCTAssertEqual(target, item.url)
                    return .redirect(url)
                }
                XCTFail("An X thumbnail must never be saved")
            } catch LinkError.invalidFile {}
        }
    }

    func testXQuotePreviewCannotRedirectToADifferentAttachmentOrHost() async throws {
        let original = try XCTUnwrap(URL(string: "https://pbs.twimg.com/media/quote.png?name=orig"))
        let preview = try XCTUnwrap(URL(string: "https://pbs.twimg.com/media/quote.png?name=small"))
        let item = MediaLink(url: original, kind: .image, referer: nil, previewURL: preview, origin: .quoted("coast"))
        for address in ["https://pbs.twimg.com/media/main.png?name=small",
                        "https://pbs.twimg.com/profile_images/author.png",
                        "https://cdn.example.org/media/quote.png?name=small",
                        "https://localhost/media/quote.png?name=small"] {
            let replacement = try XCTUnwrap(URL(string: address))
            var requests = [URL]()
            do {
                _ = try await MediaResolver.previewData(item) { url, _, _ in
                    requests.append(url)
                    if url == replacement { return .page(self.png) }
                    return .redirect(replacement)
                }
                XCTFail("Displayed an unrelated image as a quote preview: \(address)")
            } catch LinkError.invalidFile {}
            XCTAssertEqual(requests, [preview, original])
        }
    }

    func testPreviewAllowsXSizeAliasesAndNormalRedirectsOnOtherHosts() async throws {
        for (start, end) in [
            ("https://pbs.twimg.com/media/quote.png:small", "https://pbs.twimg.com/media/quote.png?name=medium"),
            ("https://i.pinimg.com/474x/pin.png", "https://cdn.example.org/images/pin.png")
        ] {
            let preview = try XCTUnwrap(URL(string: start))
            let final = try XCTUnwrap(URL(string: end))
            let item = MediaLink(url: preview, kind: .image, referer: nil, previewURL: preview)
            var requests = [URL]()
            let data = try await MediaResolver.previewData(item) { url, _, _ in
                requests.append(url)
                return url == preview ? .redirect(final) : .page(self.png)
            }
            XCTAssertEqual(data, png)
            XCTAssertEqual(requests, [preview, final])
        }
    }

    func testPreviewRejectsPrivateRedirectAndNeverFetchesVideoBytes() async throws {
        let clip = MediaLink(url: URL(string: "https://example.org/movie.mp4")!, kind: .video,
                             referer: nil, previewURL: preview)
        var seen = [URL]()
        do {
            _ = try await MediaResolver.previewData(clip) { url,_,_ in
                seen.append(url)
                return .redirect(URL(string: "https://localhost/photo.jpg")!)
            }
            XCTFail("Private URL should not load")
        } catch LinkError.invalidFile {}
        XCTAssertEqual(seen, [preview])
    }
}
