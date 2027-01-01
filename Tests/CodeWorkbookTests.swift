import Foundation
import XCTest
@testable import ToolboxCore

final class CodeWorkbookTests: XCTestCase {
    func testVerbatimNumbersFormulaSourceAndDuplicateLabels() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let values = ["00120", "12345678901234567890", "13.50", "=2+2", "13.50", " A\nB ", "00120"]
        let labels = try values.map { try XCTUnwrap(BarcodeReport.Code(format: "QR", text: $0, data: nil)) }
        var report = BarcodeReport()
        try report.append(source: "010", page: 2, codes: labels)
        try report.append(source: "A.pdf", page: 3, codes: [], unreadable: 2)
        let table = try XCTUnwrap(CodeWorkbook.pages(report, chinese: true).first)
        XCTAssertEqual(table.rows.count, values.count + 2)
        XCTAssertEqual(table.rows.dropFirst().dropLast().map { $0[4] }, values)
        XCTAssertEqual(table.rows.last?[5], "无法解码 × 2")
        let output = try CodeWorkbook.write(report, into: directory, chinese: true)
        let xml = String(decoding: try Data(contentsOf: output), as: UTF8.self)
        XCTAssertFalse(xml.contains("<f>"))
        XCTAssertTrue(xml.contains("r=\"B2\" t=\"inlineStr\""))
        for row in 2...(values.count + 1) {
            XCTAssertTrue(xml.contains("r=\"E\(row)\" t=\"inlineStr\""))
        }
        XCTAssertThrowsError(try CodeWorkbook.write(report, into: directory, chinese: true))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [output.lastPathComponent])
    }

    func testPagesHaveHeadersAndEveryValueIsKept() throws {
        var report = BarcodeReport()
        let binary = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: nil, data: Data([0,1,2])))
        try report.append(source: "1.pdf", page: 1, codes: Array(repeating: binary, count: 499))
        try report.append(source: "1.pdf", page: 2, codes: [], requestFailed: true)
        try report.append(source: "1.pdf", page: 3, codes: [binary])
        let sheets = try CodeWorkbook.pages(report, chinese: false)
        XCTAssertEqual(sheets.map { $0.rows.count }, [500, 3])
        XCTAssertEqual(sheets[1].rows[0], sheets[0].rows[0])
        XCTAssertEqual(sheets[1].rows[1][5], "Incomplete scan")
        XCTAssertEqual(sheets[1].rows[2], ["500", "1.pdf", "3", "QR · Base64", "AAEC", ""])
    }

    func testEmptyAndOversizedReportsNeverLeavePartialFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        var report = BarcodeReport()
        XCTAssertThrowsError(try CodeWorkbook.write(report, into: folder, chinese: true))
        let long = try XCTUnwrap(BarcodeReport.Code(format: "QR", text: String(repeating: "字", count: 32768), data: nil))
        try report.append(source: "test", page: nil, codes: [long])
        XCTAssertThrowsError(try CodeWorkbook.write(report, into: folder, chinese: true))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
