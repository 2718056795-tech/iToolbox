import XCTest
@testable import ToolboxCore

final class MediaFormatSignatureTests: XCTestCase {
    // One generated 16 × 16 VP9 frame, with no audio or external assets.
    private let webm = Data(base64Encoded:
        "GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAAHzEU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHWTbuMU6uEElTDZ1OsggEjTbuMU6uEHFO7a1OsggHd7AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmsCrXsYMPQkBNgIxMYXZmNjEuNy4xMDNXQYxMYXZmNjEuNy4xMDNEiYhAj0AAAAAAABZUrmvIrgEAAAAAAAA/14EBc8WIzzIYgnvBewCcgQAitZyDdW5kiIEAhoVWX1ZQOYOBASPjg4Q7msoA4JCwgRC6gRCagQJVsIRVuYEBElTDZ0B/c3OfY8CAZ8iZRaOHRU5DT0RFUkSHjExhdmY2MS43LjEwM3Nz2mPAi2PFiM8yGIJ7wXsAZ8ilRaOHRU5DT0RFUkSHmExhdmM2MS4xOS4xMDEgbGlidnB4LXZwOWfIoUWjiERVUkFUSU9ORIeTMDA6MDA6MDEuMDAwMDAwMDAwAB9DtnWw54EAo6uBAACAgkmDQgAA8AD2ADgkHBhKAAAwYAAAEL//9x2v////X9/////yKsAAHFO7a5G7j7OBALeK94EB8YIBqPCBAw=="
    )!

    func testSignaturesFromGeneratedMediaFiles() {
        let signatures: [(String, MediaKind, String, Bool)] = [
            ("49492a009c010000fd2901f06efd2901", .image, "tif", false),
            ("424d3603000000000000360000002800", .image, "bmp", false),
            ("00000020667479704d34562000000200", .video, "m4v", false),
            ("0000001c667479703367703400000200", .video, "3gp", false),
            ("52494646d6160000415649204c495354", .video, "avi", true),
            ("1a45dfa3a34286810142f7810142f2810442f381084282886d6174726f736b614287810442858102", .video, "mkv", true)
        ]
        for (signature, kind, ext, fileOnly) in signatures {
            let format = MediaFormat.detect(bytes(signature))
            XCTAssertEqual(format?.kind, kind, ext)
            XCTAssertEqual(format?.ext, ext)
            XCTAssertEqual(format?.requiresFileTransfer, fileOnly)
        }
        XCTAssertEqual(MediaFormat.detect(webm)?.ext, "webm")
        XCTAssertEqual(MediaFormat.detect(webm)?.requiresFileTransfer, true)
    }

    func testEBMLRequiresRecognizedDocTypeAtTheRoot() {
        // The word "webm" is inside an EBML Void, not a DocType.
        XCTAssertNil(MediaFormat.detect(bytes("1a45dfa388ec867765626d0000")))
        // A DocType with a declared length larger than the root boundary.
        XCTAssertNil(MediaFormat.detect(bytes("1a45dfa3854282847765626d")))
        XCTAssertNil(MediaFormat.detect(Data("0000ftypZZZZ".utf8)))
        XCTAssertNil(MediaFormat.detect(Data("<html>application/octet-stream</html>".utf8)))
    }

    func testDirectLinkCarriesDetectedFormatAndPreservesValidatedFile() async throws {
        let items = try await MediaResolver.resolve("https://example.net/media.jpg") { _, _, _ in
            .media(try XCTUnwrap(MediaFormat.detect(self.webm)))
        }
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.detectedFormat?.ext, "webm")
        XCTAssertFalse(item.canTranscribe)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try await MediaResolver.download(item, to: folder, index: 1) { _, _, destination in
            try self.webm.write(to: XCTUnwrap(destination))
            return .media(try XCTUnwrap(item.detectedFormat))
        }
        XCTAssertEqual(file.pathExtension, "webm")
        XCTAssertEqual(try Data(contentsOf: file), webm)
        let truncated = Data(webm.prefix(44))
        do {
            _ = try await MediaResolver.download(item, to: folder, index: 2) { _, _, destination in
                try truncated.write(to: XCTUnwrap(destination))
                return .media(try XCTUnwrap(MediaFormat.detect(truncated)))
            }
            XCTFail("A recognizable EBML header is not a complete video")
        } catch LinkError.invalidFile {}
    }

    private func bytes(_ hex: String) -> Data {
        let characters = Array(hex)
        return Data(stride(from: 0, to: characters.count, by: 2).map {
            UInt8(String(characters[$0...($0 + 1)]), radix: 16)!
        })
    }
}
