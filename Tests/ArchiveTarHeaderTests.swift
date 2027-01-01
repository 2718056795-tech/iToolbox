import Foundation
import XCTest
@testable import ToolboxCore

final class ArchiveTarHeaderTests: XCTestCase {
    private func header(_ magic: String = "ustar\u{0}00", size: String = "00000000001\0", type: UInt8 = 48) -> Data {
        var block = Data(count: 512)
        block.replaceSubrange(0..<5, with: "a.txt".utf8)
        block.replaceSubrange(124..<136, with: size.utf8)
        block.replaceSubrange(148..<156, with: "        ".utf8)
        block[156] = type
        block.replaceSubrange(257..<265, with: magic.utf8)
        let sum = block.reduce(0) { $0 + Int($1) }
        block.replaceSubrange(148..<156, with: (String(format: "%06o", sum) + "\0 ").utf8)
        return block
    }

    func testOnlyCompleteChecksummedHeadersMatchIncludingNonzeroBasedData() {
        for magic in ["ustar\u{0}00", "ustar  \0", "ustar 00"] {
            let block = header(magic)
            let padded = Data([9]) + block + Data([1])
            XCTAssertTrue(ArchiveTarHeader.matches(padded.dropFirst()))
            XCTAssertFalse(ArchiveTarHeader.matches(block.dropLast()))
            var changed = block
            changed[0] ^= 1
            XCTAssertFalse(ArchiveTarHeader.matches(changed))
            changed = block
            changed[154] = 56
            XCTAssertFalse(ArchiveTarHeader.matches(changed))
        }
        XCTAssertFalse(ArchiveTarHeader.matches(header("ustard!!")))
        XCTAssertFalse(ArchiveTarHeader.matches(header(size: "00000000008\0")))
    }

    func testOrdinaryTextAndZeroPaddingAreNotHeaders() {
        let text = Data((String(repeating: "a", count: 256) + "custard").utf8)
        XCTAssertEqual(text.count, 263)
        XCTAssertFalse(ArchiveTarHeader.matches(text))
        XCTAssertFalse(ArchiveTarHeader.matches(text + Data(repeating: 97, count: 512)))
        XCTAssertFalse(ArchiveTarHeader.matches(Data(count: 1024)))
    }

    func testTarBudgetChecksOnlyHeadersAndLeavesAccountingToReader() throws {
        var budget = ArchiveDirectory()
        try budget.reserve(entries: ArchiveDirectory.entryLimit - 1, bytes: ArchiveDirectory.byteLimit - 1)
        for flag: UInt8 in [75, 76, 88, 103, 120] {
            let extensionBlock = header(type: flag)
            var offsets = [Int]()
            XCTAssertThrowsError(try ArchiveTarHeader.checkNext(at: 0, length: 2048, budget: budget) { position in
                offsets.append(position)
                return position == 0 ? extensionBlock : self.header(size: "00000000002\0", type: 55)
            }) { error in
                guard case ArchiveDirectory.Failure.limit = error else { return XCTFail("\(error)") }
            }
            XCTAssertEqual(offsets, [0, 1024])
        }
        try ArchiveTarHeader.checkNext(at: 1024, length: 2048, budget: budget) { _ in self.header() }
        XCTAssertEqual(budget.remainingEntries, 1)
        XCTAssertEqual(budget.remainingBytes, 1)
        try budget.reserve(entries: 1, bytes: 1)
        try ArchiveTarHeader.checkNext(at: 0, length: 1024, budget: budget) { _ in Data(count: 512) }
        XCTAssertThrowsError(try ArchiveTarHeader.checkNext(at: 0, length: 1024, budget: budget) { _ in self.header() })
    }

    func testTarPreflightRejectsShortPayloadAndPreservesCancellation() throws {
        let budget = ArchiveDirectory()
        XCTAssertThrowsError(try ArchiveTarHeader.checkNext(at: 0, length: 512, budget: budget) { _ in self.header() })
        XCTAssertThrowsError(try ArchiveTarHeader.checkNext(at: 0, length: 1024, budget: budget) { _ in
            throw CancellationError()
        }) { XCTAssertTrue($0 is CancellationError) }
    }

    #if canImport(zlib)
    // One short stored DEFLATE block in a GZ member. Use the project's
    // independent Swift CRC so these fixtures don't need another compressor.
    private func member(_ data: Data, name: String? = nil) throws -> Data {
        let length = UInt16(data.count)
        var bytes = Data([31, 139, 8, name == nil ? 0 : 8, 0, 0, 0, 0, 0, 255])
        if let name { bytes.append(contentsOf: (name + "\0").utf8) }
        bytes.append(1)
        for n in [length, ~length] {
            bytes.append(UInt8(truncatingIfNeeded: n))
            bytes.append(UInt8(n >> 8))
        }
        var checksum: UInt32 = 0
        if !data.isEmpty {
            let stream = try ArchiveOutput(size: data.count, check: {}) { _ in }
            try stream.append(data)
            checksum = try stream.finish().checksum
        }
        bytes.append(data)
        for n in [checksum, UInt32(length)] {
            for offset in 0..<4 { bytes.append(UInt8(truncatingIfNeeded: n >> (8 * offset))) }
        }
        return bytes
    }

    private func decode(_ input: Data, limit: Int, step: Int = ArchiveOutput.chunkSize,
                        check: () throws -> Void = {}, write: (Data) throws -> Void) throws -> ArchiveGzip.Result {
        var rest = input
        return try ArchiveGzip.decode(size: input.count, tarHint: false, remainingBytes: limit, check: check,
                                      read: { count in
            let chunk = rest.prefix(min(count, step))
            rest = rest.dropFirst(chunk.count)
            return chunk
        }, write: write)
    }

    func testConcatenatedMembersAndSplitHeaderAcrossShortReads() throws {
        let gz = try member(Data("123".utf8), name: "out.txt") + member(Data()) + member(Data("456789".utf8))
        var saved = Data()
        let result = try decode(gz, limit: 9, step: 1) { saved.append($0) }
        XCTAssertEqual(result.fileName, "out.txt")
        XCTAssertFalse(result.isTar)
        XCTAssertEqual(result.checksum, 0xcbf43926)
        XCTAssertEqual(saved, Data("123456789".utf8))
        let block = header()
        let split = try member(block.prefix(259)) + member(block.dropFirst(259)) + member(Data([42]))
        let tar = try decode(split, limit: 1, step: 7) { _ in }
        XCTAssertTrue(tar.isTar)
        XCTAssertEqual(tar.size, 513)
        let empty = try decode(member(Data(), name: "empty.txt"), limit: 1) { _ in XCTFail() }
        XCTAssertEqual(empty.size, 0)
        XCTAssertEqual(empty.fileName, "empty.txt")
    }

    func testCumulativeLimitCancelsBeforeReadingTheRestAndChecksEveryTrailer() throws {
        let part = try member(Data(repeating: 1, count: 512))
        let next = try member(Data(repeating: 2, count: 256))
        let input = part + next
        var sizes = [Int]()
        var read = 0
        XCTAssertThrowsError(try ArchiveGzip.decode(size: input.count, tarHint: false, remainingBytes: 513,
                                                   check: {}, read: { count in
            let start = read
            read += min(count, 16)
            return input[start..<read]
        }, write: { sizes.append($0.count) })) { error in
            guard case ArchiveDirectory.Failure.limit = error else { return XCTFail("\(error)") }
        }
        XCTAssertLessThan(read, input.count)
        XCTAssertEqual(sizes, [512])
        sizes = []
        XCTAssertThrowsError(try decode(input, limit: 768, check: {
            if !sizes.isEmpty { throw CancellationError() }
        }) { sizes.append($0.count) }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(sizes, [512])
        XCTAssertThrowsError(try decode(input.dropLast(), limit: 768) { _ in })
        for index in [part.count - 8, input.count - 8, input.count - 4] {
            var broken = input
            broken[index] ^= 1
            XCTAssertThrowsError(try decode(broken, limit: 768) { _ in })
        }
    }
    #endif
}
