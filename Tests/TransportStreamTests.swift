import XCTest
@testable import ToolboxCore

final class TransportStreamTests: XCTestCase {
    private func packets(_ count: Int) -> Data {
        var bytes = Data()
        for index in 0..<count {
            bytes.append(contentsOf: [0x47, 0x41, 0, UInt8(0x10 | (index & 15))])
            bytes.append(Data(repeating: 0, count: 184))
        }
        return bytes
    }

    func testProbeCanEndInTheMiddleOfAPacket() {
        var bytes = packets(25)
        bytes[3] = 0x30
        bytes[4] = 7
        bytes[191] = 0x20
        bytes[192] = 183
        XCTAssertTrue(TransportStream.valid(bytes.prefix(4096)))
        XCTAssertTrue(TransportStream.valid(bytes.dropFirst(188)))
        bytes[24 * 188] = 0
        XCTAssertFalse(TransportStream.valid(bytes))
        XCTAssertFalse(TransportStream.valid(packets(2)))
        XCTAssertFalse(TransportStream.valid(Data("<html>Access denied</html>".utf8)))
    }

    func testRejectsInvalidPacketHeadersAndFiller() {
        for (position, value) in [(0, 0), (1, 0x80), (3, 0x90), (3, 0), (3, 0x20)] {
            var bytes = packets(5)
            bytes[188 * 4 + position] = UInt8(value)
            XCTAssertFalse(TransportStream.valid(bytes))
        }
        var bytes = packets(4)
        bytes[3] = 0x30
        bytes[4] = 183
        XCTAssertFalse(TransportStream.valid(bytes))
        bytes = packets(4)
        for index in 0..<4 {
            bytes[index * 188 + 1] = 0x1f
            bytes[index * 188 + 2] = 0xff
        }
        XCTAssertFalse(TransportStream.valid(bytes))
    }

    func testFallbackPreservesSourceAndNeverOverwritesExistingFiles() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.ts")
        let output = folder.appendingPathComponent("out.mp4")
        let bytes = packets(5) // Correct transport headers but no decodable video.
        try bytes.write(to: source)
        let converted = try await TransportStream.export(source, to: output)
        XCTAssertFalse(converted)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["source.ts"])
        let existing = Data("existing".utf8)
        try existing.write(to: output)
        let replaced = try await TransportStream.export(source, to: output)
        XCTAssertFalse(replaced)
        XCTAssertEqual(try Data(contentsOf: output), existing)
    }

    func testCancellationIsNotReportedAsFallback() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ts")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await TransportStream.export(source, to: source.appendingPathExtension("mp4"))
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}
