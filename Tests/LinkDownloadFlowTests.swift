import XCTest
@testable import ToolboxCore

final class LinkDownloadFlowTests: XCTestCase {
    private let page = URL(string: "https://media.example.com/master.m3u8")!

    func testBothTweetAnimationTypesPreserveMP4() async throws {
        for type in ["gif", "animated_gif", "video"] {
            let data = Data("""
            {"tweet":{"media":{"all":[{"type":"\(type)","url":"https://video.twimg.com/video/sample.mp4"}]}}}
            """.utf8)
            let items = try await MediaResolver.resolve("https://x.com/i/status/123") { _,_,_ in .page(data) }
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?.kind, .video)
            XCTAssertEqual(items.first?.isAnimated, type != "video")
        }
    }

    func testTranscriptionSkipsPhotoAndSilentAnimationInMixedPost() async throws {
        let data = Data("""
        {"tweet":{"media":{"all":[
          {"type":"photo","url":"https://pbs.twimg.com/media/sample.jpg"},
          {"type":"animated_gif","url":"https://video.twimg.com/video/animation.mp4"},
          {"type":"video","url":"https://video.twimg.com/video/talk.mp4"}
        ]}}}
        """.utf8)
        let links = try await MediaResolver.resolve("https://x.com/i/status/123") { _,_,_ in .page(data) }
        XCTAssertEqual(links.count, 3)
        XCTAssertEqual(links.filter(\.canTranscribe).map(\.url.lastPathComponent), ["talk.mp4"])
        XCTAssertTrue(MediaLink(url: page, kind: .hls, referer: nil).canTranscribe)
    }

    func testPlaylistDetectionFromPageAndDirectWithoutExtension() async throws {
        let html = #"<video><source src="content/master.m3u8?v=42"></video>"#
        let embedded = WebMediaParser.parse(html, pageURL: page)
        XCTAssertEqual(embedded.first?.kind, .hls)
        XCTAssertEqual(embedded.first?.url.absoluteString, "https://media.example.com/content/master.m3u8?v=42")
        let links = try await MediaResolver.resolve("https://example.org/watch?id=123") { _,_,_ in
            .page(Data("\u{feff}#EXTM3U\n#EXTINF:1,\nvideo.ts\n#EXT-X-ENDLIST".utf8))
        }
        XCTAssertEqual(links.first?.kind, .hls)
    }

    func testNeverRequestProtectedMedia() async throws {
        let item = MediaLink(url: page, kind: .hls, referer: nil)
        var count = 0
        do {
            _ = try await MediaResolver.download(item, to: FileManager.default.temporaryDirectory, index: 1) { _,_,_ in
                count += 1
                return .page(Data("""
                #EXTM3U
                #EXTINF:3,
                first.ts
                #EXT-X-KEY:METHOD=SAMPLE-AES,URI="protected"
                #EXTINF:2,
                second.ts
                #EXT-X-ENDLIST
                """.utf8))
            }
            XCTFail("Expected rejection")
        } catch HLSPlaylist.Issue.protectedContent {}
        XCTAssertEqual(count, 1)
    }

    func testMasterResolvesVariantAndDropsIncompleteOutput() async throws {
        let item = MediaLink(url: page, kind: .hls, referer: nil)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        var requested = [String]()
        var packet = Data([0x47,0x41,0,0x10])
        packet.append(Data(repeating: 0, count: 184))
        do {
            _ = try await MediaResolver.download(item, to: directory, index: 1) { url,_,_ in
                requested.append(url.path)
                switch url.lastPathComponent {
                case "master.m3u8": return .page(Data("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=400000\nv/list.m3u8".utf8))
                case "list.m3u8": return .page(Data("#EXTM3U\n#EXTINF:2,\n1.ts\n#EXTINF:2,\n2.ts\n#EXT-X-ENDLIST".utf8))
                case "1.ts": return .page(packet + packet + packet)
                default: return .page(Data("<html>not media</html>".utf8))
                }
            }
            XCTFail("Unexpected partial file")
        } catch HLSDownloadError.invalidSegment(2) {}
        XCTAssertEqual(requested, ["/master.m3u8","/v/list.m3u8","/v/1.ts","/v/2.ts"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testFragmentHeadersAndBounds() {
        func box(_ tag: String) -> Data { Data([0,0,0,8]) + Data(tag.utf8) }
        let header = box("ftyp") + box("moov")
        let media = box("moof") + box("mdat")
        XCTAssertTrue(HLSDownloader.validFragment(header, initialization: true))
        XCTAssertTrue(HLSDownloader.validFragment(media, initialization: false))
        XCTAssertFalse(HLSDownloader.validFragment(media.dropLast(), initialization: false))
        XCTAssertFalse(HLSDownloader.validFragment(header + box("pssh"), initialization: true))
        XCTAssertFalse(HLSDownloader.validFragment(Data(repeating: 255, count: 16), initialization: false))
    }
}
