import XCTest
@testable import ToolboxCore

final class Code128ReaderTests: XCTestCase {
    // Independent module vectors, including start, checksum and stop.
    private let a = "211214 111323 131123 2331112"

    private func row(_ pattern: String, quiet: Int = 10) -> [UInt8] {
        let margin = [UInt8](repeating: 255, count: quiet * 3)
        var line = margin
        for (index, width) in pattern.compactMap(\.wholeNumberValue).enumerated() {
            line += repeatElement(index.isMultiple(of: 2) ? 0 : 255, count: width * 3)
        }
        return line + margin
    }

    private func scan(_ line: [UInt8], height: Int = 20) throws -> [[UInt8]] {
        let pixels = Array(Array(repeating: line, count: height).joined())
        return try Code128Reader.scan(pixels, width: line.count, height: height).map(\.bytes)
    }

    func testSetsShiftLeadingZerosAndTransitions() throws {
        XCTAssertEqual(try scan(row(a)), [[65]])
        XCTAssertEqual(try scan(row("211232 212222 113141 122312 113222 2331112")), [Array("009907".utf8)])
        XCTAssertEqual(try scan(row("211412 111422 411311 121124 111323 122411 2331112")), [[0, 97, 65]])
        XCTAssertEqual(try scan(row("211214 111323 113141 112232 114131 131123 122231 2331112")),
                       [Array("A12B".utf8)])
    }

    func testQuarterTurnsAndDistinctEqualLabels() throws {
        let line = row(a)
        XCTAssertEqual(try scan(line + line), [[65], [65]])
        XCTAssertEqual(try scan(Array(line.reversed())), [[65]])
        let blank = [UInt8](repeating: 255, count: line.count)
        let rows = Array(repeating: line, count: 8) + [blank] + Array(repeating: line, count: 8)
        let upright = try Code128Reader.scan(Array(rows.joined()), width: line.count, height: rows.count)
        XCTAssertEqual(upright.map(\.y), [0, 9])
        for column in [line, Array(line.reversed())] {
            let pixels = column.flatMap { Array(repeating: $0, count: 12) }
            XCTAssertEqual(try Code128Reader.scan(pixels, width: 12, height: line.count).map(\.bytes), [[65]])
        }
    }

    func testRejectedChecksumStopQuietZoneFNCAndIsolatedRows() throws {
        XCTAssertTrue(try scan(row("211214 131123 131123 2331112")).isEmpty)
        XCTAssertTrue(try scan(row("211214 111323 131123 233111")).isEmpty)
        XCTAssertTrue(try scan(row("211214 411131 111323 121421 2331112")).isEmpty)
        XCTAssertTrue(try scan(row(a, quiet: 9)).isEmpty)
        XCTAssertTrue(try scan(row(a), height: 2).isEmpty)
        XCTAssertTrue(try scan([UInt8](repeating: 255, count: 200)).isEmpty)
    }

    func testBoundsAndMidScanCancellation() throws {
        XCTAssertThrowsError(try Code128Reader.scan([], width: Int.max, height: Int.max))
        XCTAssertThrowsError(try Code128Reader.scan([1], width: 1, height: 2))
        let line = row(a)
        var checks = 0
        XCTAssertThrowsError(try Code128Reader.scan(Array(Array(repeating: line, count: 30).joined()),
                                                    width: line.count, height: 30) {
            checks += 1
            if checks == 8 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 8)
    }

    func testFailedPageIsNotReportedAsEmpty() throws {
        var report = BarcodeReport()
        try report.append(source: "labels.pdf", page: 1, codes: [])
        try report.append(source: "labels.pdf", page: 2, codes: [], requestFailed: true)
        XCTAssertEqual(report.text(empty: "empty", unreadable: "unreadable", failed: "failed"),
                       "[1] labels.pdf · 1\nempty\n\n[2] labels.pdf · 2\nfailed\n")
    }
}
