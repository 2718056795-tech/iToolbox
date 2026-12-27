#if targetEnvironment(simulator)
import Foundation
import XCTest
@testable import iToolbox

final class TableCSVTests: XCTestCase {
    func testDuplicatePageNumbersAndMidBatchFailureNeverOverwriteCSV() async throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let reader = TableReader()
        let prior = job.appending(path: "第1页-表1.csv")
        let previous = Data("Prior export".utf8)
        try previous.write(to: prior)
        let first = ExtractedTable(page: 1, number: 1, estimated: false, rows: [["Item", "Price"], ["01", "-17.25"]])
        var second = first
        second.rows[1] = ["02", "12.5%"]
        var broken = first
        broken.rows[1] = []
        do {
            _ = try await reader.export([first, broken], as: .csv, into: job)
            XCTFail("Invalid table was published")
        } catch is DocumentIssue {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: job.path), [prior.lastPathComponent])
        let files = try await reader.export([first, second], as: .csv, into: job)
        XCTAssertEqual(Set(files).count, 2)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, [first.csv(), second.csv()])
        XCTAssertEqual(try Data(contentsOf: prior), previous)
    }
}
#endif
