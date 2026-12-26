import XCTest
@testable import ToolboxCore

final class MediaFormatSignatureTests: XCTestCase {
    // One generated 16 × 16 VP9 frame, with no audio or external assets.
    private let webm = Data(base64Encoded:
        "GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAAHzEU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHWTbuMU6uEElTDZ1OsggEjTbuMU6uEHFO7a1OsggHd7AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmsCrXsYMPQkBNgIxMYXZmNjEuNy4xMDNXQYxMYXZmNjEuNy4xMDNEiYhAj0AAAAAAABZUrmvIrgEAAAAAAAA/14EBc8WIzzIYgnvBewCcgQAitZyDdW5kiIEAhoVWX1ZQOYOBASPjg4Q7msoA4JCwgRC6gRCagQJVsIRVuYEBElTDZ0B/c3OfY8CAZ8iZRaOHRU5DT0RFUkSHjExhdmY2MS43LjEwM3Nz2mPAi2PFiM8yGIJ7wXsAZ8ilRaOHRU5DT0RFUkSHmExhdmM2MS4xOS4xMDEgbGlidnB4LXZwOWfIoUWjiERVUkFUSU9ORIeTMDA6MDA6MDEuMDAwMDAwMDAwAB9DtnWw54EAo6uBAACAgkmDQgAA8AD2ADgkHBhKAAAwYAAAEL//9x2v////X9/////yKsAAHFO7a5G7j7OBALeK94EB8YIBqPCBAw=="
    )!

    // One 2 × 2 uncompressed frame in an OpenDML AVIX form, inside a rec list.
    private let openDML = Data(base64Encoded:
        "UklGRvAAAABBVkkgTElTVNgAAABoZHJsYXZpaDgAAABAQg8AEAAAAAAAAAAAAAAAAQAAAAAAAAABAAAAEAAAAAIAAAACAAAAAAAAAAAAAAAAAAAAAAAAAExJU1R0AAAAc3RybHN0cmg4AAAAdmlkc0RJQiAAAAAAAAAAAAAAAAABAAAAAQAAAAAAAAABAAAAEAAAAAAAAAAAAAAAAAAAAAIAAgBzdHJmKAAAACgAAAACAAAAAgAAAAEAGAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAABMSVNUEAAAAG9kbWxkbWxoBAAAAAEAAABMSVNUBAAAAG1vdmlSSUZGNAAAAEFWSVhMSVNUKAAAAG1vdmlMSVNUHAAAAHJlYyAwMGRiEAAAAAAA/wAA/wAA/wAA/wAAAAA="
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

    func testQuickTimeWithoutBrandBoxRequiresAnExplicitReasonableAtomLength() {
        let valid = [
            "000000086672656500000011",
            "000000087769646500000011",
            "000000116d64617411223344",
            "000000106d6f6f7600000008",
            "000000016d6461740000000000000020"
        ]
        for atom in valid {
            XCTAssertEqual(MediaFormat.detect(bytes(atom)), MediaFormat(kind: .video, ext: "mov"), atom)
        }

        let invalid = [
            "000000046672656500000011", // Length smaller than its header.
            "000000006d64617411223344", // Implicit end of file gives no evidence while probing.
            "000000086d6f6f7600000000", // Empty movie metadata.
            "200000006d64617411223344", // Over the download limit.
            "000000016d64617400000000", // Incomplete extended header.
            "0000000177696465000000000000000f"
        ]
        for atom in invalid { XCTAssertNil(MediaFormat.detect(bytes(atom)), atom) }
        XCTAssertNil(MediaFormat.detect(Data("0000free<html>sign in</html>".utf8)))
    }

    func testAVIRequiresVideoTrackAndMatchingNonemptyChunkAcrossForms() throws {
        let format = MediaFormat(kind: .video, ext: "avi")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try openDML.write(to: file)
        XCTAssertTrue(try format.validatesVideoContainer(at: file))

        let frame = try XCTUnwrap(openDML.range(of: Data("00db".utf8)))
        var wrongStream = openDML
        wrongStream.replaceSubrange(frame, with: Data("01db".utf8))
        try wrongStream.write(to: file)
        XCTAssertFalse(try format.validatesVideoContainer(at: file))

        try Data(openDML.dropLast(1)).write(to: file)
        XCTAssertFalse(try format.validatesVideoContainer(at: file))

        let labelsOnly = bytes("5249464620000000415649204c495354050000006864726c00004c495354050000006d6f76690000")
        try labelsOnly.write(to: file)
        XCTAssertEqual(MediaFormat.detect(labelsOnly), format)
        XCTAssertFalse(try format.validatesVideoContainer(at: file))
    }

    func testMP4AndMOVRequireAVideoMediaHandler() throws {
        for ext in ["mp4", "mov"] {
            let videoTrack = atom("trak", atom("mdia", handler("vide")))
            XCTAssertTrue(try validatesContainer(movie(ext, tracks: videoTrack), ext: ext), ext)

            let audioTrack = atom("trak", atom("mdia", handler("soun")))
            XCTAssertFalse(try validatesContainer(movie(ext, tracks: audioTrack), ext: ext), ext)
        }
    }

    func testReusedURLAfterTruncationAndRestoration() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let track = atom("trak", atom("mdia", handler("vide")))
        for data in [openDML, webm, movie("mp4", tracks: track, payload: Data(repeating: 1, count: 6000))] {
            try data.write(to: file)
            let format = try XCTUnwrap(MediaFormat.detect(data))
            // Deliberately prime the URL resource cache. A response may be
            // retried or truncated while retaining the same URL instance.
            _ = try file.resourceValues(forKeys: [.fileSizeKey])
            XCTAssertTrue(try format.validatesVideoContainer(at: file))
            let writer = try FileHandle(forWritingTo: file)
            try writer.truncate(atOffset: UInt64(data.count - 1))
            try writer.close()
            XCTAssertEqual(try Data(contentsOf: file).count, data.count - 1)
            XCTAssertFalse(try format.validatesVideoContainer(at: file), format.ext)
            try data.write(to: file, options: .atomic)
            XCTAssertTrue(try format.validatesVideoContainer(at: file), format.ext)
        }
    }

    func testMP4AndMOVIgnoreVideoMarkersOutsideTheHandlerSubtype() throws {
        let audioTrack = atom("trak", atom("mdia", handler("soun", name: "vide")))
        let decoys = [
            atom("udta", handler("vide")),
            atom("trak", handler("vide")),
            atom("mdia", handler("vide"))
        ]
        for ext in ["mp4", "mov"] {
            for decoy in decoys {
                let file = movie(ext, tracks: audioTrack + decoy, payload: Data("vide".utf8))
                XCTAssertFalse(try validatesContainer(file, ext: ext), ext)
            }
        }
    }

    func testWebMAndMKVRequireAVideoTrack() throws {
        for (ext, fixture) in [("webm", webm), ("mkv", try matroskaFixture())] {
            XCTAssertTrue(try validatesContainer(fixture, ext: ext), ext)

            let videoType = try XCTUnwrap(fixture.range(of: bytes("838101")))
            var audioOnly = fixture
            audioOnly.replaceSubrange(videoType, with: bytes("838102"))
            XCTAssertFalse(try validatesContainer(audioOnly, ext: ext), ext)
        }
    }

    func testWebMAndMKVRequireABlockOnTheDeclaredVideoTrack() throws {
        for (ext, fixture) in [("webm", webm), ("mkv", try matroskaFixture())] {
            XCTAssertNotNil(fixture.range(of: bytes("d78101")), ext)
            let videoBlock = try XCTUnwrap(fixture.range(of: bytes("a3ab81000080")))
            var wrongTrack = fixture
            wrongTrack[videoBlock.lowerBound + 2] = 0x82
            XCTAssertFalse(try validatesContainer(wrongTrack, ext: ext), ext)
        }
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

    private func validatesContainer(_ data: Data, ext: String) throws -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sample").appendingPathExtension(ext)
        try data.write(to: file)
        let format = try XCTUnwrap(MediaFormat.detect(data))
        XCTAssertEqual(format.ext, ext)
        return try format.validatesVideoContainer(at: file)
    }

    private func movie(_ ext: String, tracks: Data, payload: Data = Data([1])) -> Data {
        let brand = Data((ext == "mov" ? "qt  " : "isom").utf8)
        return atom("ftyp", brand + Data(repeating: 0, count: 4)) + atom("moov", tracks) + atom("mdat", payload)
    }

    private func handler(_ subtype: String, name: String = "") -> Data {
        let header = Data(repeating: 0, count: 8)
        let reserved = Data(repeating: 0, count: 12)
        return atom("hdlr", header + Data(subtype.utf8) + reserved + Data(name.utf8) + Data([0]))
    }

    private func atom(_ name: String, _ payload: Data) -> Data {
        var length = UInt32(payload.count + 8).bigEndian
        let size = withUnsafeBytes(of: &length) { Data($0) }
        return size + Data(name.utf8) + payload
    }

    private func matroskaFixture() throws -> Data {
        let webmDocType = try XCTUnwrap(webm.range(of: bytes("4282847765626d")))
        var mkv = webm
        // The leading EBML header has a single-byte size. Matroska adds four DocType bytes.
        XCTAssertEqual(mkv[4], 0x9f)
        mkv[4] += 4
        mkv.replaceSubrange(webmDocType, with: bytes("428288") + Data("matroska".utf8))
        return mkv
    }

    private func bytes(_ hex: String) -> Data {
        let characters = Array(hex)
        return Data(stride(from: 0, to: characters.count, by: 2).map {
            UInt8(String(characters[$0...($0 + 1)]), radix: 16)!
        })
    }
}
