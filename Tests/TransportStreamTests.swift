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

    func testAssembledStreamRequiresDeclaredVideoWithPESPayload() throws {
        let association = pat([(1, 0x1000)])
        let videoMap = pmt(program: 1, pid: 0x1000, streamType: 0x1b, streamPID: 0x100)
        let audioMap = pmt(program: 1, pid: 0x1000, streamType: 0x0f, streamPID: 0x100)
        let video = packet(pid: 0x100, start: true, payload: pes())
        let audio = packet(pid: 0x100, start: true, payload: pes(streamID: 0xc0))
        let nullPacket = packet(pid: 0x1fff, start: false, payload: [0xff])
        XCTAssertTrue(try hasVideo(association + videoMap + video))
        XCTAssertFalse(try hasVideo(association + audioMap + audio))
        XCTAssertFalse(try hasVideo(association + videoMap + nullPacket))
        XCTAssertFalse(try hasVideo(association + videoMap + audio))
        XCTAssertFalse(try hasVideo(association + videoMap + video.dropLast()))
    }

    func testReadsMultipleProgramsAndSpansTheFileReadBoundary() throws {
        let audioMap = pmt(program: 1, pid: 0x1000, streamType: 0x0f, streamPID: 0x100)
        let videoMap = pmtSection(program: 2, streamType: 0x1b, streamPID: 0x101)
        let first = packet(pid: 0x1001, start: true, payload: [0] + videoMap.prefix(7))
        let second = packet(pid: 0x1001, start: false, counter: 1, payload: Array(videoMap.dropFirst(7)))
        let padding = packet(pid: 0x1fff, start: false, payload: [0xff])
        var bytes = pat([(1, 0x1000), (2, 0x1001)]) + audioMap
        for _ in 0..<509 { bytes.append(padding) }
        bytes += first + second
        let video = packet(pid: 0x101, start: true, payload: pes())
        XCTAssertTrue(try hasVideo(bytes + video))
    }

    func testRejectsCorruptProgramTableAndDroppedVideoContinuation() throws {
        let association = pat([(1, 0x1000)])
        let map = pmt(program: 1, pid: 0x1000, streamType: 0x1b, streamPID: 0x100)
        let video = pes()
        let start = packet(pid: 0x100, start: true, counter: 15, payload: Array(video.prefix(10)))
        let continuation = packet(pid: 0x100, start: false, counter: 0, payload: Array(video.dropFirst(10)))
        let jumped = packet(pid: 0x100, start: false, counter: 1, payload: Array(video.dropFirst(10)))
        XCTAssertTrue(try hasVideo(association + map + start + continuation))
        XCTAssertTrue(try hasVideo(association + map + start + start + continuation))
        XCTAssertFalse(try hasVideo(association + map + start + jumped))

        var signaled = jumped
        signaled[5] = 0x80
        XCTAssertTrue(try hasVideo(association + map + start + signaled))

        var corrupted = map
        corrupted[corrupted.count - 1] ^= 1
        XCTAssertFalse(try hasVideo(association + corrupted + start + continuation))
    }

    func testPresentationTimestampsSpanClockWrapAndRejectPacketAlignedCut() throws {
        let tables = pat([(1, 0x1000)]) + pmt(program: 1, pid: 0x1000, streamType: 0x1b, streamPID: 0x100)
        let wrap = 1 << 33
        let prefix = tables + timedVideoPacket(pts: wrap - 45_000, counter: 0)
        let complete = prefix + timedVideoPacket(pts: 0, counter: 1)
            + timedVideoPacket(pts: wrap - 22_500, counter: 2) + timedVideoPacket(pts: 22_500, counter: 3)
        XCTAssertTrue(try hasVideo(complete, minimum: 0.95))
        XCTAssertFalse(try hasVideo(complete, minimum: 1.5))
        XCTAssertFalse(try hasVideo(prefix, minimum: 0.95))
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/MediaCheck/ts/part-0.ts")
        XCTAssertTrue(try TransportStream.hasVideo(at: source, minimumDuration: 0.95))
        XCTAssertFalse(try TransportStream.hasVideo(at: source, minimumDuration: 1.5))
    }

    func testDecodeTimestampsRejectMissingTrailingBFrames() throws {
        let tables = pat([(1, 0x1000)]) + pmt(program: 1, pid: 0x1000, streamType: 0x1b, streamPID: 0x100)
        // Decode order of a 10 fps stream with consecutive B frames. The last
        // reference frame is already present when the two trailing B frames are lost.
        let presentation = [2, 5, 3, 4, 8, 6, 7, 11, 9, 10]
        let origin = (1 << 33) - 27_000
        let mask = (1 << 33) - 1
        let frames = presentation.enumerated().map { index, frame in
            let decode = index + 1
            return timedVideoPacket(pts: (origin + frame * 9_000) & mask,
                                    dts: decode == frame ? nil : (origin + decode * 9_000) & mask,
                                    counter: UInt8(index))
        }
        XCTAssertTrue(try hasVideo(frames.reduce(tables, +), minimum: 0.95))
        XCTAssertFalse(try hasVideo(frames.dropLast(2).reduce(tables, +), minimum: 0.85))
    }

    func testVariableOrMissingDecodeTimestampsKeepPresentationEstimate() throws {
        let tables = pat([(1, 0x1000)]) + pmt(program: 1, pid: 0x1000, streamType: 0x1b, streamPID: 0x100)
        let presentation = [2, 5, 3, 4, 8, 6, 7, 11, 9, 13]
        let variableDecode = [0, 1, 2, 3, 4, 5, 6, 7, 9, 10]
        let variable = presentation.enumerated().map { index, frame in
            timedVideoPacket(pts: frame * 9_000, dts: variableDecode[index] * 9_000, counter: UInt8(index))
        }
        XCTAssertTrue(try hasVideo(variable.reduce(tables, +), minimum: 1.15))
        let missing = presentation.enumerated().map { index, frame in
            timedVideoPacket(pts: index == 4 ? nil : frame * 9_000,
                             dts: index == 4 ? nil : index * 9_000, counter: UInt8(index))
        }
        XCTAssertTrue(try hasVideo(missing.reduce(tables, +), minimum: 1.15))
    }

    private func timedVideoPacket(pts: Int?, dts: Int? = nil, counter: UInt8) -> Data {
        func timestamp(_ time: Int, marker: UInt8) -> [UInt8] {
            [marker | UInt8((time >> 29) & 14),
             UInt8(truncatingIfNeeded: time >> 22),
             UInt8(truncatingIfNeeded: (time >> 14) & 0xfe) | 1,
             UInt8(truncatingIfNeeded: time >> 7),
             UInt8(truncatingIfNeeded: time << 1) | 1]
        }
        var timing: [UInt8] = []
        if let pts { timing += timestamp(pts, marker: dts == nil ? 0x21 : 0x31) }
        if let dts { timing += timestamp(dts, marker: 0x11) }
        let flags: UInt8 = dts != nil ? 0xc0 : (pts != nil ? 0x80 : 0)
        let body = [0, 0, 1, 0xe0, 0, UInt8(9 + timing.count), 0x80, flags, UInt8(timing.count)]
            + timing + pes().suffix(6)
        return packet(pid: 0x100, start: true, counter: counter, payload: body)
    }

    private func hasVideo(_ bytes: Data, minimum: Double = 0) throws -> Bool {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ts")
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try TransportStream.hasVideo(at: url, minimumDuration: minimum)
    }

    private func packet(pid: Int, start: Bool, counter: UInt8 = 0, payload: [UInt8]) -> Data {
        let adaptation = 183 - payload.count
        let bytes = [0x47, UInt8(pid >> 8) | (start ? 0x40 : 0), UInt8(pid & 0xff), 0x30 | counter,
                     UInt8(adaptation), 0]
        return Data(bytes + Array(repeating: 0xff, count: adaptation - 1) + payload)
    }

    private func pat(_ programs: [(number: UInt8, pid: Int)]) -> Data {
        var section: [UInt8] = [0, 0xb0, UInt8(9 + 4 * programs.count), 0, 1, 0xc1, 0, 0]
        for (number, pid) in programs {
            section += [0, number, 0xe0 | UInt8(pid >> 8), UInt8(pid & 0xff)]
        }
        return packet(pid: 0, start: true, payload: [0] + checksum(section))
    }

    private func pmt(program: UInt8, pid: Int, streamType: UInt8, streamPID: Int) -> Data {
        packet(pid: pid, start: true, payload: [0] + pmtSection(program: program, streamType: streamType, streamPID: streamPID))
    }

    private func pmtSection(program: UInt8, streamType: UInt8, streamPID: Int) -> [UInt8] {
        let high = 0xe0 | UInt8(streamPID >> 8)
        let low = UInt8(streamPID & 0xff)
        return checksum([2, 0xb0, 18, 0, program, 0xc1, 0, 0, high, low, 0xf0, 0,
                         streamType, high, low, 0xf0, 0])
    }

    private func checksum(_ section: [UInt8]) -> [UInt8] {
        var crc: UInt32 = 0xffff_ffff
        for byte in section {
            crc ^= UInt32(byte) << 24
            for _ in 0..<8 {
                crc = (crc << 1) ^ (crc & 0x8000_0000 == 0 ? 0 : 0x04c1_1db7)
            }
        }
        return section + [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: crc >> $0) }
    }

    private func pes(streamID: UInt8 = 0xe0) -> [UInt8] {
        [0, 0, 1, streamID, 0, 9, 0x80, 0, 0, 0, 0, 1, 0x65, 0x88, 0x80]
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
