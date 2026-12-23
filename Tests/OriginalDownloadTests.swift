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
        do {
            _ = try await MediaResolver.download(item, to: FileManager.default.temporaryDirectory, index: 1) { url, _, _ in
                XCTAssertEqual(url, self.clean)
                return .redirect(self.preview)
            }
            XCTFail("A preview must never be exported")
        } catch LinkError.watermarked {}
    }

    func testDirectVideoStartsAtPlaybackEndpoint() async throws {
        let items = try await MediaResolver.resolve("https://aweme.snssdk.com/aweme/v1/playwm/?video_id=test") { url,_,_ in
            XCTAssertEqual(url.pathComponents.last, "play")
            return .media(.init(kind: .video, ext: "mp4"))
        }
        XCTAssertTrue(items.allSatisfy { !ChineseMediaParser.isWatermarked($0.url) })
    }

    func testOriginalXPhotoAndPreviewSizesAreSeparate() async throws {
        let media = try await MediaResolver.resolve("https://x.com/i/status/42") { _, _, _ in
            .page(Data(#"{"tweet":{"media":{"all":[{"type":"photo","url":"https://pbs.twimg.com/media/post?format=jpg&name=large"}]}}}"#.utf8))
        }
        XCTAssertEqual(media.first?.url.query, "format=jpg&name=orig")
        XCTAssertEqual(media.first?.previewURL?.query, "format=jpg&name=small")
        XCTAssertEqual(media.first?.alternatives.first?.query, "format=jpg&name=large")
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
