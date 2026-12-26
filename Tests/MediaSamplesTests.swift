import XCTest
#if canImport(AVFoundation)
import AVFoundation
#endif
@testable import ToolboxCore

/// Exercise the same original files as the public self-test kit without relying on the network.
final class MediaSamplesTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private let files = FileManager.default

    private func workspace() throws -> URL {
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    func testOriginalImagesAndVideosSurviveRoundTrip() async throws {
        let folder = try workspace()
        defer { try? files.removeItem(at: folder) }
        let images = ["jpg", "png", "gif", "webp", "heic", "avif", "tif", "bmp"]
        let videos = ["mp4", "mov", "m4v", "3gp", "3g2", "avi", "mkv", "webm"]
        for (index, ext) in (images + videos).enumerated() {
            let path: String
            switch ext {
            case "mov": path = "Docs/Orbit.mov"
            case "mp4": path = "UITests/Video/ITBCaptions.mp4"
            case "heic": path = "Docs/MediaCheck/solid.heic"
            default: path = "Docs/MediaCheck/orbit." + ext
            }
            let original = try Data(contentsOf: root.appendingPathComponent(path))
            let load: MediaResolver.Fetch = { _, _, destination in
                if let destination { try original.write(to: destination, options: .withoutOverwriting) }
                return .media(try XCTUnwrap(MediaFormat.detect(original), ext))
            }
            // The filename deliberately provides no extension or format hints.
            let links = try await MediaResolver.resolve("https://example.org/original?id=\(index)", fetch: load)
            let item = try XCTUnwrap(links.first, ext)
            XCTAssertEqual(links.count, 1, ext)
            XCTAssertEqual(item.kind, images.contains(ext) ? .image : .video, ext)
            let copy = try await MediaResolver.download(item, to: folder, index: index + 1, fetch: load)
            XCTAssertEqual(copy.pathExtension, ext)
            XCTAssertEqual(try Data(contentsOf: copy), original, ext)
        }
    }

    func testCompleteTransportStreamUsesEveryPartAndChecksRemuxedTrack() async throws {
        let folder = try workspace()
        defer { try? files.removeItem(at: folder) }
        let base = root.appendingPathComponent("Docs/MediaCheck/ts")
        let item = MediaLink(url: try XCTUnwrap(URL(string: "https://example.org/playlist.m3u8")),
                             kind: .hls, referer: nil)
        var requests = [String]()
        let result = try await MediaResolver.download(item, to: folder, index: 1) { url, _, _ in
            requests.append(url.lastPathComponent)
            return .page(try Data(contentsOf: base.appendingPathComponent(url.lastPathComponent)))
        }
        let segments = (0..<4).map { "part-\($0).ts" }
        XCTAssertEqual(requests, ["playlist.m3u8"] + segments)
        if result.pathExtension == "ts" {
            let original = try segments.reduce(into: Data()) { data, path in
                try data.append(Data(contentsOf: base.appendingPathComponent(path)))
            }
            XCTAssertEqual(try Data(contentsOf: result), original)
            XCTAssertTrue(try TransportStream.hasVideo(at: result, minimumDuration: 3.99))
        } else {
            XCTAssertEqual(result.pathExtension, "mp4")
            #if canImport(AVFoundation)
            let asset = AVURLAsset(url: result)
            let videos = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(videos.first)
            let range = try await track.load(.timeRange)
            XCTAssertGreaterThanOrEqual(range.duration.seconds, 3.85)
            XCTAssertLessThanOrEqual(range.duration.seconds, 4.15)
            #else
            XCTFail("A remux requires AVFoundation")
            #endif
        }
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), [result.lastPathComponent])
    }

    func testOneSecondOfValidPacketsCannotFulfillLongerPlaylistOrReplaceOriginal() async throws {
        let folder = try workspace()
        defer { try? files.removeItem(at: folder) }
        let segment = root.appendingPathComponent("Docs/MediaCheck/ts/part-0.ts")
        let bytes = try Data(contentsOf: segment)
        let item = MediaLink(url: try XCTUnwrap(URL(string: "https://example.org/clip.m3u8")),
                             kind: .hls, referer: nil)
        do {
            _ = try await MediaResolver.download(item, to: folder, index: 1) { url, _, _ in
                if url.pathExtension == "m3u8" {
                    return .page(Data("#EXTM3U\n#EXTINF:2,\npart.ts\n#EXT-X-ENDLIST".utf8))
                }
                return .page(bytes)
            }
            XCTFail("An intact one-second segment is insufficient for a two-second playlist")
        } catch HLSDownloadError.noVideo {}
        let local = folder.appendingPathComponent("input.ts")
        try bytes.write(to: local)
        let mp4 = folder.appendingPathComponent("out.mp4")
        let exported = try await TransportStream.export(local, to: mp4, minimumVideoDuration: 1.9)
        XCTAssertFalse(exported)
        XCTAssertEqual(try Data(contentsOf: local), bytes)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["input.ts"])
    }
}
