import Foundation
import XCTest
@testable import ToolboxCore

final class ArchiveDirectoryTests: XCTestCase {
    private func fixture(count: Int = 1) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".zip")
        try Data().write(to: url, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var zip = OfficeArchive(file: handle)
        for i in 0..<count { try zip.add("\(i).txt", "abc") }
        try zip.finish()
        return url
    }

    private func little(_ values: [Int]) -> Data {
        Data(values.flatMap { n in (0..<4).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) } })
    }

    func testValidSingleDiskArchiveWithCommentAndCRC() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        var bytes = try Data(contentsOf: url)
        bytes[bytes.count - 2] = 6
        bytes.append(contentsOf: "remark".utf8)
        try bytes.write(to: url)
        var budget = ArchiveDirectory()
        let result = try budget.inspect(url) {}
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.checksum, 0x352441c2)
        XCTAssertEqual(result.first?.compressed, 3)
        XCTAssertEqual(budget.remainingBytes, 512 * 1024 * 1024 - 3)
    }

    func testDeclaredCountAndEntryBudgetCoverEntireBatch() throws {
        let full = try fixture(count: 1_000)
        defer { try? FileManager.default.removeItem(at: full) }
        let one = try fixture()
        defer { try? FileManager.default.removeItem(at: one) }
        var budget = ArchiveDirectory()
        XCTAssertEqual(try budget.inspect(full) {}.count, 1_000)
        XCTAssertThrowsError(try budget.inspect(one) {}) { error in
            guard case ArchiveDirectory.Failure.limit = error else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testInterruptedInspectionDoesNotChargeForAPartialDirectory() throws {
        let url = try fixture(count: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        var budget = ArchiveDirectory()
        try budget.reserve(entries: 998, bytes: ArchiveDirectory.byteLimit - 6)
        var checks = 0
        XCTAssertThrowsError(try budget.inspect(url) {
            checks += 1
            if checks == 3 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(budget.remainingEntries, 2)
        XCTAssertEqual(budget.remainingBytes, 6)
        XCTAssertEqual(try budget.inspect(url) {}.count, 2)
        XCTAssertEqual(budget.remainingEntries, 0)
        XCTAssertEqual(budget.remainingBytes, 0)
    }

    func testZIPReportsUnsupportedEncryptionAndVolumesSeparately() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try Data(contentsOf: url)
        let header = try XCTUnwrap(original.range(of: little([0x02014b50]))?.lowerBound)
        var budget = ArchiveDirectory()
        // Model only the format markers. No password or encrypted content is needed.
        var encrypted = original
        encrypted[6] |= 1
        encrypted[header + 8] |= 1
        try encrypted.write(to: url)
        XCTAssertThrowsError(try budget.inspect(url) {}) { error in
            guard case ArchiveDirectory.Failure.encryptedZIP = error else { return XCTFail("\(error)") }
        }
        var split = original
        split[split.count - 22 + 4] = 1
        let firstVolume = little([0x08074b50]) + original.prefix(header)
        for volume in [firstVolume, split] {
            try volume.write(to: url)
            XCTAssertThrowsError(try budget.inspect(url) {}) { error in
                guard case ArchiveDirectory.Failure.splitZIP = error else { return XCTFail("\(error)") }
            }
        }
        XCTAssertEqual(budget.remainingEntries, ArchiveDirectory.entryLimit)
        XCTAssertEqual(budget.remainingBytes, ArchiveDirectory.byteLimit)
    }

    func testExpandedByteBudgetIsSharedAcrossArchives() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let small = try fixture()
        defer { try? FileManager.default.removeItem(at: small) }
        // Exercise metadata accounting without allocating a half-gigabyte fixture.
        var bytes = try Data(contentsOf: url)
        let central = try XCTUnwrap(bytes.range(of: little([0x02014b50]))?.lowerBound)
        bytes[8] = 8
        bytes[central + 10] = 8
        for position in [22, central + 24] {
            bytes.replaceSubrange(position..<(position + 4), with: little([ArchiveDirectory.byteLimit - 3]))
        }
        try bytes.write(to: url)
        var budget = ArchiveDirectory()
        _ = try budget.inspect(url) {}
        _ = try budget.inspect(small) {}
        XCTAssertEqual(budget.remainingBytes, 0)
        XCTAssertThrowsError(try budget.inspect(small) {}) { error in
            guard case ArchiveDirectory.Failure.limit = error else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testMalformedHeadersPartialDirectoryAndHugeDeclaration() throws {
        let url = try fixture(count: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try Data(contentsOf: url)
        let end = original.count - 22
        let central = try XCTUnwrap(original.range(of: little([0x02014b50]))?.lowerBound)
        let second = central + 46 + 5
        // Lower the declared count, corrupt a later header, or contradict the
        // local filename, compression method or checksum.
        for index in [end + 8, end + 10, end + 12, end + 16, second, second + 8, 8, 14, 30, central + 46] {
            var damaged = original
            damaged[index] ^= 1
            try damaged.write(to: url)
            var budget = ArchiveDirectory()
            XCTAssertThrowsError(try budget.inspect(url) {}, "Accepted bad byte at \(index)")
        }
        var shorter = original
        shorter[end + 8] = 1
        shorter[end + 10] = 1
        try shorter.write(to: url)
        var budget = ArchiveDirectory()
        XCTAssertThrowsError(try budget.inspect(url) {})
        var huge = original
        huge.replaceSubrange((central + 24)..<(central + 28), with: little([ArchiveDirectory.byteLimit + 1]))
        try huge.write(to: url)
        XCTAssertThrowsError(try budget.inspect(url) {}) { error in
            guard case ArchiveDirectory.Failure.limit = error else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testStreamingDescriptorWithAndWithoutSignature() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try Data(contentsOf: url)
        let central = try XCTUnwrap(original.range(of: little([0x02014b50]))?.lowerBound)
        for signature in [[], [0x08074b50]] {
            var data = original
            let descriptor = little(signature + [0x352441c2, 3, 3])
            data[6] |= 8
            data[central + 8] |= 8
            data.replaceSubrange(14..<26, with: Data(repeating: 0, count: 12))
            data[data.count - 6] = UInt8(central + descriptor.count)
            data.insert(contentsOf: descriptor, at: central)
            try data.write(to: url)
            var budget = ArchiveDirectory()
            XCTAssertEqual(try budget.inspect(url) {}.count, 1)
            data[central + descriptor.count - 1] ^= 1
            try data.write(to: url)
            XCTAssertThrowsError(try budget.inspect(url) {})
        }
    }

    func testZIP64RecordsAndCancellationDuringInspection() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        var data = try Data(contentsOf: url)
        let end = data.count - 22
        let central = try XCTUnwrap(data.range(of: little([0x02014b50]))?.lowerBound)
        let record = little([0x06064b50, 44, 0, 0x002d002d, 0, 0, 1, 0, 1, 0, end - central, 0, central, 0])
        let locator = little([0x07064b50, 0, end, 0, 1])
        data.insert(contentsOf: record + locator, at: end)
        try data.write(to: url)
        var budget = ArchiveDirectory()
        XCTAssertEqual(try budget.inspect(url) {}.count, 1)
        var checks = 0
        XCTAssertThrowsError(try budget.inspect(url) {
            checks += 1
            if checks == 2 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
    }
}
