import Foundation
import XCTest
@testable import ToolboxCore

final class ArchiveOutputTests: XCTestCase {
    func testCRCAndBytesAcrossNonzeroBasedSlices() throws {
        let bytes = Data("_123456789".utf8)
        var saved = Data()
        let output = try ArchiveOutput(size: 9, check: {}) { saved.append($0) }
        try output.append(bytes[1..<4])
        try output.append(bytes[4...])
        let member = try output.finish()
        XCTAssertEqual(saved, Data("123456789".utf8))
        XCTAssertEqual(member.size, 9)
        XCTAssertEqual(member.checksum, 0xcbf43926)
    }

    func testInvalidSizesIncompleteAndExcessOutputCannotFinish() throws {
        for size in [0, -1, ArchiveDirectory.byteLimit + 1] {
            XCTAssertThrowsError(try ArchiveOutput(size: size, check: {}) { _ in XCTFail() })
        }
        var saved = Data()
        let output = try ArchiveOutput(size: 3, check: {}) { saved.append($0) }
        try output.append(Data([1]))
        XCTAssertThrowsError(try output.append(Data([2, 3, 4])))
        XCTAssertEqual(saved, Data([1]))
        XCTAssertThrowsError(try output.finish())
    }

    func testCancellationBetweenChunksAndBeforeCompletion() throws {
        let bytes = Data(repeating: 7, count: ArchiveOutput.chunkSize + 1)
        var writes = [Int]()
        let output = try ArchiveOutput(size: bytes.count, check: {
            if !writes.isEmpty { throw CancellationError() }
        }) { writes.append($0.count) }
        XCTAssertThrowsError(try output.append(bytes)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(writes, [ArchiveOutput.chunkSize])

        let progress = Progress(totalUnitCount: 1)
        let last = try ArchiveOutput(size: 1, check: {
            if progress.isCancelled { throw CancellationError() }
        }) { _ in progress.cancel() }
        try last.append(Data([1]))
        XCTAssertThrowsError(try last.finish()) { XCTAssertTrue($0 is CancellationError) }
    }

    func testFailedWritePreservesErrorAndDoesNotConsumeBytes() throws {
        let output = try ArchiveOutput(size: 1, check: {}) { _ in throw CocoaError(.fileWriteOutOfSpace) }
        XCTAssertThrowsError(try output.append(Data([1]))) {
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteOutOfSpace)
        }
        XCTAssertThrowsError(try output.finish())
    }
}
