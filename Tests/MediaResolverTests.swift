import XCTest
@testable import ToolboxCore

final class MediaResolverTests: XCTestCase {
    func testShareCaptionAndLinks() throws {
        XCTAssertEqual(try ShareURL.extract("复制这段话 http://xhslink.com/o/1ABC，打开小红书。").absoluteString, "https://xhslink.com/o/1ABC")
        XCTAssertEqual(try ShareURL.extract("https://cdn.example.org/风景.jpg").lastPathComponent, "风景.jpg")
        let note = try ShareURL.extract("图文 https://www.xiaohongshu.com/explore/abc?key=A%2BB%3D&x=1#hash")
        XCTAssertEqual(ShareURL.requestURL(for: note).absoluteString, "https://www.xiaohongshu.com/explore/abc?key=A%2BB%3D&x=1")
        XCTAssertEqual(ShareURL.origin(note)?.absoluteString, "https://www.xiaohongshu.com/")
        for path in ["www.douyin.com/video/123", "www.douyin.com/note/123", "douyin.com/user/a?modal_id=123"] {
            XCTAssertEqual(ShareURL.requestURL(for: try ShareURL.extract("https://" + path)).absoluteString,
                           "https://www.iesdouyin.com/share/video/123/")
        }
    }

    func testRejectCredentialsLocalHostsAndFakeDomains() throws {
        for value in ["https://localhost/abc", "http://127.0.0.1/", "https://[::1]/", "https://printer.local/",
                      "https://169.254.169.254", "https://name:pass@example.com", "https://example.org:9999",
                      "file:///private/abc", "data:text/html,hello", "https://1.0x1/"] {
            XCTAssertThrowsError(try ShareURL.extract(value), value)
        }
        let fake = try ShareURL.extract("https://x.com.example.org/person/status/123")
        XCTAssertEqual(ShareURL.requestURL(for: fake), fake)
    }

    func testTweetFromRedirectUsesIDOnlyAndKeepsOrder() async throws {
        let tweet = #"""
        {"code":200,"tweet":{"id":"123","media":{"all":[
          {"type":"photo","url":"https://pbs.twimg.com/media/img.jpg"},
          {"type":"video","url":"https://video.twimg.com/low.mp4","variants":[
            {"content_type":"application/x-mpegURL","url":"https://video.twimg.com/list.m3u8"},
            {"content_type":"video/mp4","bitrate":1200,"url":"https://video.twimg.com/high.mp4"},
            {"content_type":"video/mp4","bitrate":90,"url":"https://video.twimg.com/low.mp4"}]},
          {"type":"photo","url":"https://pbs.twimg.com/media/img.jpg"},
          {"type":"photo","url":"https://unrelated.example.org/track.jpg"}
        ]}}}
        """#
        let media = try await MediaResolver.resolve("分享 https://t.co/example") { url, referer, target in
            XCTAssertNil(referer)
            XCTAssertNil(target)
            if url.host == "t.co" { return .redirect(URL(string: "https://twitter.com/foo/status/123/video/1?share=private")!) }
            XCTAssertEqual(url.absoluteString, "https://api.fxtwitter.com/2/status/123")
            return .page(Data(tweet.utf8))
        }
        XCTAssertEqual(media.map(\.url.lastPathComponent), ["img.jpg", "high.mp4"])
        XCTAssertEqual(media.map(\.kind), [.image, .video])
    }

    func testRejectRedirectLoopAndLocalDestination() async {
        for path in ["https://example.org/", "http://192.168.1.1/private"] {
            var count = 0
            do {
                _ = try await MediaResolver.resolve("https://example.org/") { _, _, _ in
                    count += 1
                    return .redirect(URL(string: path)!)
                }
                XCTFail("Expected unsafe destination to fail")
            } catch { XCTAssertEqual(count, 1) }
        }
    }

    func testRestrictedPostDoesNotReturnLogo() async {
        do {
            _ = try await MediaResolver.resolve("https://xhslink.com/o/post") { _, _, _ in
                .page(Data(#"<meta property="og:image" content="https://cdn.example.com/logo.png">"#.utf8))
            }
            XCTFail("Expected access restriction")
        } catch { XCTAssertTrue(error.localizedDescription.contains("小红书")) }
    }

    func testFileSniffing() {
        XCTAssertNil(MediaFormat.detect(Data("<html>login required</html>".utf8)))
        XCTAssertNil(MediaFormat.detect(Data()))
        XCTAssertEqual(MediaFormat.detect(Data([0xff,0xd8,0xff] + Array(repeating: 0, count: 12)))?.ext, "jpg")
        XCTAssertEqual(MediaFormat.detect(Data("RIFF1234WEBP".utf8))?.ext, "webp")
        XCTAssertEqual(MediaFormat.detect(Data("0000ftypisom".utf8))?.kind, .video)
        XCTAssertEqual(MediaFormat.detect(Data("0000ftypheic".utf8))?.kind, .image)
        XCTAssertNil(MediaFormat.detect(Data("0000ftypM4A ".utf8)))
    }

    func testProbeAndDownloadWithoutExtension() async throws {
        let media = try await MediaResolver.resolve("https://cdn.example.com/blob?signature=xyz") { _, _, _ in
            .media(.init(kind: .image, ext: "png"))
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        let file = try await MediaResolver.download(media[0], to: directory, index: 2) { _, _, part in
            try png.write(to: XCTUnwrap(part))
            return .media(try XCTUnwrap(MediaFormat.detect(png)))
        }
        XCTAssertEqual(file.lastPathComponent, "iToolbox-002.png")
        XCTAssertEqual(try Data(contentsOf: file), png)
        do {
            _ = try await MediaResolver.download(media[0], to: directory, index: 1) { _, _, part in
                try png.write(to: XCTUnwrap(part))
                throw CancellationError()
            }
            XCTFail("Cancelled transfer succeeded")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [file.lastPathComponent])
    }
}
