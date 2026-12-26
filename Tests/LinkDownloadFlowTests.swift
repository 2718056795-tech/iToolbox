import XCTest
@testable import ToolboxCore

final class LinkDownloadFlowTests: XCTestCase {
    private let page = URL(string: "https://media.example.com/master.m3u8")!

    func testBothTweetAnimationTypesPreserveMP4() async throws {
        for type in ["gif", "animated_gif", "video"] {
            let data = Data("""
            {"tweet":{"id":"123","media":{"all":[{"type":"\(type)","url":"https://video.twimg.com/video/sample.mp4"}]}}}
            """.utf8)
            let items = try await MediaResolver.resolve("https://x.com/i/status/123") { _,_,_ in .page(data) }
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?.kind, .video)
            XCTAssertEqual(items.first?.isAnimated, type != "video")
        }
    }

    func testTranscriptionSkipsPhotoAndSilentAnimationInMixedPost() async throws {
        let data = Data("""
        {"tweet":{"id":"123","media":{"all":[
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

    func testTransientFailureRetriesOnlyTheMissingPartBeforeAppending() async throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/MediaCheck/frag")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let progress = Progress(totalUnitCount: -1)
        let item = MediaLink(url: page, kind: .hls, referer: nil)
        var visits = [String]()
        let output = try await MediaResolver.download(item, to: directory, index: 1, progress: progress) { url, _, dest in
            XCTAssertNil(dest)
            let name = url.lastPathComponent == "master.m3u8" ? "playlist.m3u8" : url.lastPathComponent
            visits.append(name)
            if name == "part-2.m4s" {
                XCTAssertEqual(progress.completedUnitCount, 3)
                if visits.filter({ $0 == name }).count == 1 { throw LinkError.http(503) }
            }
            return .page(try Data(contentsOf: source.appendingPathComponent(name)))
        }
        let parts = ["init.mp4", "part-0.m4s", "part-1.m4s", "part-2.m4s", "part-3.m4s"]
        XCTAssertEqual(visits, ["playlist.m3u8"] + parts.prefix(4) + parts.suffix(2))
        XCTAssertTrue(progress.isFinished)
        XCTAssertEqual(progress.totalUnitCount, 5)
        let original = try parts.reduce(into: Data()) { data, name in
            try data.append(Data(contentsOf: source.appendingPathComponent(name)))
        }
        XCTAssertEqual(try Data(contentsOf: output), original)
    }

    func testRetryLimitLeavesNoPartialMovie() async throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/MediaCheck/ts")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let item = MediaLink(url: page, kind: .hls, referer: nil)
        var visits = [String]()
        do {
            _ = try await MediaResolver.download(item, to: directory, index: 1) { url, _, _ in
                let name = url.lastPathComponent == "master.m3u8" ? "playlist.m3u8" : url.lastPathComponent
                visits.append(name)
                if name == "part-1.ts" { throw LinkError.http(502) }
                return .page(try Data(contentsOf: source.appendingPathComponent(name)))
            }
            XCTFail("Must not skip a missing segment")
        } catch LinkError.http(502) {}
        XCTAssertEqual(visits, ["playlist.m3u8", "part-0.ts", "part-1.ts", "part-1.ts", "part-1.ts"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testNoAutomaticRetryForDenialsRateLimitsPreviewsAndFileWrites() async throws {
        for failure in [LinkError.http(401), .http(403), .http(404), .http(429), .retryLater, .invalidFile] {
            var calls = 0
            do {
                _ = try await MediaResolver.follow(page) { _, _, _ in calls += 1; throw failure }
                XCTFail("Expected failure")
            } catch { XCTAssertEqual(error.localizedDescription, failure.localizedDescription) }
            XCTAssertEqual(calls, 1)
        }
        for preview in [true, false] {
            var calls = 0
            do {
                _ = try await MediaResolver.follow(page, destination: preview ? nil : FileManager.default.temporaryDirectory,
                                                   preview: preview) { _, _, _ in calls += 1; throw LinkError.http(503) }
                XCTFail("Expected failure")
            } catch LinkError.http(503) {}
            XCTAssertEqual(calls, 1)
        }
    }

    func testServerRequestedDelayIsRespected() async throws {
        for hint in ["9", "-1", "Sun, 06 Nov 1994 08:49:37 GMT", "9999999999999999999999", ""] {
            guard case .retryLater = LinkError.responseFailure(status: 503, retryAfter: hint) else {
                return XCTFail("Do not retry sooner than the server allows")
            }
        }
        guard case .http(429) = LinkError.responseFailure(status: 429, retryAfter: "1") else {
            return XCTFail("Rate limited requests must not be retried")
        }
        var calls = 0
        let started = ContinuousClock.now
        _ = try await MediaResolver.follow(page) { _, _, _ in
            calls += 1
            if calls == 1 { throw LinkError.responseFailure(status: 503, retryAfter: " 1 ") }
            return .page(Data())
        }
        XCTAssertEqual(calls, 2)
        XCTAssertGreaterThanOrEqual(started.duration(to: .now), .milliseconds(990))
    }

    func testRetryWaitRespectsCancellation() async throws {
        let link = page
        let start = expectation(description: "First request")
        start.assertForOverFulfill = true
        let operation = Task {
            try await MediaResolver.follow(link) { _, _, _ in
                start.fulfill()
                throw URLError(.networkConnectionLost)
            }
        }
        await fulfillment(of: [start], timeout: 4)
        operation.cancel()
        do {
            _ = try await operation.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testFragmentHeadersAndBounds() throws {
        func box(_ tag: String) -> Data { Data([0,0,0,8]) + Data(tag.utf8) }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/MediaCheck/frag")
        let header = try Data(contentsOf: source.appendingPathComponent("init.mp4"))
        let media = try Data(contentsOf: source.appendingPathComponent("part-0.m4s"))
        XCTAssertNil(HLSFragment(box("ftyp") + box("moov")))
        let parser = try XCTUnwrap(HLSFragment(header))
        XCTAssertEqual(try XCTUnwrap(parser.videoDuration(in: media)), 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(parser.videoDuration(in: (box("free") + media).dropFirst(8))), 1, accuracy: 0.001)
        XCTAssertNil(parser.videoDuration(in: box("moof") + box("mdat")))
        XCTAssertNil(parser.videoDuration(in: media.dropLast()))
        XCTAssertNil(HLSFragment(header + box("pssh")))
        XCTAssertNil(parser.videoDuration(in: Data(repeating: 255, count: 16)))
        let mark = try XCTUnwrap(media.range(of: Data("mdat".utf8)))
        let prefix = media.prefix(mark.lowerBound - 4)
        XCTAssertNil(parser.videoDuration(in: prefix + box("mdat")))
        // Well-formed top-level length, but much shorter than the declared trun.
        XCTAssertNil(parser.videoDuration(in: prefix + Data([0,0,0,9]) + Data("mdat".utf8) + Data([42])))
        var empty = media
        empty.resetBytes(in: mark.upperBound..<media.endIndex)
        XCTAssertNil(parser.videoDuration(in: empty))
        var oversized = media
        let count = try XCTUnwrap(media.range(of: Data("trun".utf8))).upperBound + 4
        oversized.replaceSubrange(count..<(count+4), with: [255, 255, 255, 255])
        XCTAssertNil(parser.videoDuration(in: oversized))
        var badOffset = media
        badOffset.replaceSubrange((count+4)..<(count+8), with: [128, 0, 0, 0])
        XCTAssertNil(parser.videoDuration(in: badOffset))
        XCTAssertTrue(HLSDownloader.coversPlaylist(3.98, expected: 4))
        XCTAssertFalse(HLSDownloader.coversPlaylist(3, expected: 4))
    }

    func testMissingMovieOrShorterThanPlaylistDoesNotPublishAFile() async throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/MediaCheck/frag")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = MediaLink(url: page, kind: .hls, referer: nil)
        for fragmented in [true, false] {
            do {
                _ = try await MediaResolver.download(item, to: folder, index: 1) { url, _, _ in
                    if url == self.page {
                        let map = fragmented ? "#EXT-X-MAP:URI=\"init.mp4\"\n" : ""
                        let path = fragmented ? "part-0.m4s" : "part.ts"
                        return .page(Data("#EXTM3U\n\(map)#EXTINF:4,\n\(path)\n#EXT-X-ENDLIST".utf8))
                    }
                    if fragmented { return .page(try Data(contentsOf: source.appendingPathComponent(url.lastPathComponent))) }
                    let packet = Data([0x47, 0x41, 0, 0x10]) + Data(repeating: 0, count: 184)
                    return .page(packet + packet + packet)
                }
                XCTFail("A packet header is not proof of a complete video")
            } catch HLSDownloadError.noVideo { XCTAssertFalse(fragmented) }
              catch HLSDownloadError.shortMovie { XCTAssertTrue(fragmented) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        }
    }
}
