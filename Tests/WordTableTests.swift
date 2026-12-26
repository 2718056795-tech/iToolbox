import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import XCTest
@testable import ToolboxCore

final class WordTableTests: XCTestCase {
    private func destination() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("表格.docx")
    }

    private func table(_ rows: [[String]], merged: [ExtractedTable.Cell] = []) -> ExtractedTable {
        ExtractedTable(page: 1, number: 1, estimated: false, rows: rows, merged: merged)
    }

    private func document(_ tables: [ExtractedTable]) throws -> String {
        let url = try destination()
        try WordDocument.writeTables(tables, to: url)
        let xml = try OfficeText.archiveMember(Data(contentsOf: url), name: "word/document.xml")
        let parser = XMLParser(data: xml)
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? "Invalid XML")
        return String(decoding: xml, as: UTF8.self)
    }

    func testNativeTablesKeepOrderAndLiteralText() throws {
        let first = table([["  000123  ", "-15.30"], ["甲\r\n乙\r丙\n\n丁\t<&>\u{0}\u{fffe}", "=1+1"]])
        let second = ExtractedTable(page: 2, number: 1, estimated: true, rows: [["第二张", "🍵"]])
        let xml = try document([first, second])
        let parts = xml.components(separatedBy: "</w:tbl><w:p/><w:tbl>")
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(xml.components(separatedBy: "<w:tbl>").count - 1, 2)
        XCTAssertEqual(xml.components(separatedBy: "<w:tr>").count - 1, 3)
        XCTAssertEqual(xml.components(separatedBy: "<w:tc>").count - 1, 6)
        XCTAssertTrue(parts[0].contains(#"<w:t xml:space="preserve">  000123  </w:t>"#))
        for value in ["-15.30", "甲", "乙", "丙", "丁", "<w:tab/>", "&lt;&amp;&gt;", "=1+1"] {
            XCTAssertTrue(parts[0].contains(value), value)
        }
        XCTAssertEqual(parts[0].components(separatedBy: "<w:br/>").count - 1, 4)
        XCTAssertTrue(parts.last?.contains("第二张") == true)
        XCTAssertTrue(parts.last?.contains("🍵") == true)
        XCTAssertFalse(xml.contains("<w:drawing"))
        XCTAssertFalse(xml.contains("<w:instrText"))
    }

    func testRectangularAndSingleAxisMergesUseReviewedRows() throws {
        var grid = table([["旧值", "", "纵"], ["", "", ""], ["横", "", "尾"]], merged: [
            .init(rows: 2...2, columns: 0...1, text: "横"),
            .init(rows: 0...1, columns: 2...2, text: "纵"),
            .init(rows: 0...1, columns: 0...1, text: "旧值")
        ])
        grid.rows[0][0] = "校正 001"
        let xml = try document([grid])
        XCTAssertTrue(xml.contains("校正 001"))
        XCTAssertFalse(xml.contains("旧值"))
        XCTAssertEqual(xml.components(separatedBy: "<w:tc>").count - 1, 6)
        let span = #"<w:gridSpan w:val="2"/>"#
        XCTAssertEqual(xml.components(separatedBy: span).count - 1, 3)
        for value in ["restart", "continue"] {
            let vertical = "<w:vMerge w:val=\"\(value)\"/>"
            XCTAssertEqual(xml.components(separatedBy: vertical).count - 1, 2)
            XCTAssertTrue(xml.contains(span + vertical))
        }
        XCTAssertEqual(xml.components(separatedBy: #"<w:tcW w:w="6240""#).count - 1, 3)
    }

    func testClearingTheLastValueKeepsTheGridWithoutRestoringOCRText() throws {
        let merge = ExtractedTable.Cell(rows: 0...0, columns: 0...1, text: "旧内容")
        let xml = try document([table([["", ""]], merged: [merge])])
        XCTAssertFalse(xml.contains("旧内容"))
        XCTAssertTrue(xml.contains(#"<w:gridSpan w:val="2"/>"#))
        XCTAssertTrue(xml.contains("<w:p/></w:tc>"))
    }

    func testEditsAnywhereUnderMergeExpandTheWholeRectangle() throws {
        let merge = ExtractedTable.Cell(rows: 0...1, columns: 0...1, text: "抬头")
        for (row, column, edit) in [(0, 1, "右侧"), (1, 0, "下方"), (1, 1, "  ")] {
            var grid = table([["抬头", ""], ["", ""]], merged: [merge])
            grid.rows[row][column] = edit
            let xml = try document([grid])
            XCTAssertFalse(xml.contains("<w:gridSpan"))
            XCTAssertFalse(xml.contains("<w:vMerge"))
            XCTAssertEqual(xml.components(separatedBy: "<w:tc>").count - 1, 4)
            XCTAssertTrue(xml.contains(">\(edit)</w:t>"))
        }
    }

    func testOverlappingDuplicateAndOutOfBoundsMergesDoNotCorruptGrid() throws {
        let valid = ExtractedTable.Cell(rows: 0...1, columns: 1...2, text: "合并")
        let grid = table([["左", "合并", ""], ["", "", ""], ["底", "", "末"]], merged: [
            .init(rows: Int.min...Int.max, columns: 0...1, text: ""),
            .init(rows: 0...0, columns: 0...Int.max, text: ""),
            .init(rows: 0...0, columns: -1...1, text: ""),
            .init(rows: 2...3, columns: 0...1, text: ""),
            .init(rows: 0...0, columns: 0...0, text: ""),
            valid, valid,
            .init(rows: 1...1, columns: 0...1, text: ""),
            .init(rows: 1...2, columns: 1...1, text: "")
        ])
        let xml = try document([grid])
        XCTAssertEqual(xml.components(separatedBy: "<w:tc>").count - 1, 7)
        XCTAssertEqual(xml.components(separatedBy: "<w:gridSpan ").count - 1, 2)
        XCTAssertEqual(xml.components(separatedBy: "<w:vMerge ").count - 1, 2)
        for value in ["左", "合并", "底", "末"] { XCTAssertTrue(xml.contains(value)) }
    }

    func testMaximumDimensionsAndExactGridWidth() throws {
        let row = Array(repeating: "值", count: 63)
        let xml = try document([table([row]), table(Array(repeating: ["行"], count: 500))])
        let widths = xml.components(separatedBy: #"<w:gridCol w:w=""#).dropFirst().compactMap {
            Int($0.prefix(while: { $0 != "\"" }))
        }
        XCTAssertEqual(widths.count, 64)
        XCTAssertTrue(widths.allSatisfy { $0 > 0 })
        XCTAssertEqual(widths.prefix(63).reduce(0, +), 9360)
        XCTAssertEqual(widths.last, 9360)
        XCTAssertEqual(xml.components(separatedBy: "<w:tr>").count - 1, 501)
    }

    func testInvalidDimensionsAndCumulativeXMLLimitLeaveNoFiles() throws {
        let url = try destination()
        let good = table([["A", "B"]])
        XCTAssertThrowsError(try WordDocument.writeTables([], to: url))
        let invalid: [[[String]]] = [
            [], [[]], [["A"], ["B", "C"]], [["A", "B"], ["C"]],
            [Array(repeating: "X", count: 64)], Array(repeating: ["X"], count: 501)
        ]
        for rows in invalid {
            XCTAssertThrowsError(try WordDocument.writeTables([good, table(rows)], to: url))
        }
        let expanded = table([["A" + String(repeating: "\t", count: 120_000)]])
        XCTAssertThrowsError(try WordDocument.writeTables([expanded, expanded], to: url))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), [])
    }

    func testCancellationAndOverwriteProtection() async throws {
        let url = try destination()
        let grid = table([["原始"]])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try WordDocument.writeTables([grid], to: url)
        }
        do {
            try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), [])
        try WordDocument.writeTables([grid], to: url)
        let original = try Data(contentsOf: url)
        XCTAssertThrowsError(try WordDocument.writeTables([table([["修改"]])], to: url))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }
}
