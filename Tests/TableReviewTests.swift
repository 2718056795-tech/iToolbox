import Foundation
import XCTest
@testable import ToolboxCore

final class TableReviewTests: XCTestCase {
    private typealias Cell = ExtractedTable.Cell
    private typealias Position = ExtractedTable.Position

    private func directory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func receipt(_ lines: [String]) throws -> ExtractedTable {
        let input = lines.enumerated().map { index, text in
            ExtractedTable.Fragment(bounds: CGRect(x: 0.1, y: 0.9 - CGFloat(index) * 0.1, width: 0.8, height: 0.05),
                                    text: text, confidence: 0.98)
        }
        return try XCTUnwrap(ExtractedTable.estimate(input, page: 1))
    }

    private func worksheet(_ table: ExtractedTable) throws -> String {
        let file = try ExcelWorkbook.write([table], into: directory())
        let xml = try OfficeText.archiveMember(Data(contentsOf: file), name: "xl/worksheets/sheet1.xml")
        return String(decoding: xml, as: UTF8.self)
    }

    func testSignedAndGroupedAmountsReadBackAsWholeValuesInCSVAndWorkbook() throws {
        let lines = ["退款 - 17.25", "折让 − 9.50", "甲 1 234.56", "乙 9\u{202F}876.54", "丙 -1\u{A0}234.00"]
        let table = try receipt(lines)
        let expected = [["退款", "-17.25"], ["折让", "-9.50"], ["甲", "1234.56"], ["乙", "9876.54"], ["丙", "-1234.00"]]
        XCTAssertEqual(table.rows, expected)
        XCTAssertEqual(table.flagged.count, 10)
        let file = try directory().appendingPathComponent("receipt.csv")
        try table.csv().write(to: file)
        let text = try PlainNoteText.render(DocumentMarkdown.convert(file, title: ""))
        XCTAssertEqual(text, expected.map { $0.joined(separator: "\t") + "\n" }.joined())
        let xml = try worksheet(table)
        for (i, row) in expected.enumerated() {
            XCTAssertEqual(table.readings[Position(row: i, column: 1)], [lines[i]])
            XCTAssertTrue(xml.contains(#"<c r="B\#(i+1)" s="2" t="n"><v>\#(row[1])</v></c>"#))
        }
    }

    func testAmbiguousQuantityAndMalformedGroupingLeaveSourceEditable() throws {
        var table = try receipt(["茶 2 17.25", "牛奶 - 1 23.00", "丙 ¥ - 12.00", "丁 6.00"])
        XCTAssertEqual(table.rows, [["茶 2 17.25", ""], ["牛奶 - 1 23.00", ""], ["丙", "¥-12.00"], ["丁", "6.00"]])
        let price = Position(row: 1, column: 1)
        XCTAssertTrue(table.flagged.contains(price))
        table.correct(price, to: "-123.00")
        XCTAssertFalse(table.flagged.contains(price))
        XCTAssertNil(table.readings[price])
        XCTAssertTrue(try worksheet(table).contains("<v>-123.00</v>"))
        XCTAssertFalse(table.flagged.contains(Position(row: 3, column: 1)))
    }

    func testDetachedSignAcrossColumnsRequiresReviewWithoutMovingCells() throws {
        let labels = ["退款", "−", "17.25"]
        let cells = labels.enumerated().map { i, text in
            Cell(rows: 0...0, columns: i...i, text: text, confidence: 0.99)
        }
        let fragments = labels.enumerated().map { i, text in
            ExtractedTable.Fragment(bounds: CGRect(x: CGFloat(i) * 0.25, y: 0.6, width: 0.2, height: 0.1),
                                    text: text, confidence: 0.99)
        }
        let grid = try XCTUnwrap(ExtractedTable.structured(cells, page: 1, number: 1))
        let estimate = try XCTUnwrap(ExtractedTable.estimate(fragments, page: 1))
        for table in [grid,estimate] {
            XCTAssertEqual(table.rows, [labels])
            XCTAssertEqual(table.flagged.count, 2)
            XCTAssertEqual(table.readings[Position(row: 0, column: 2)], ["− 17.25"])
        }
    }

    func testInvalidCandidatesKeepTheirPageAndTableNumbers() {
        let valid = [Cell(rows: 1...1, columns: 1...1, text: "1.00")]
        var page = ExtractedTable.PageResult()
        page.append(valid, page: 12)
        page.append([Cell(rows: 500...500, columns: 1...1, text: "123")], page: 12)
        page.append(valid, page: 12)
        page.append([Cell(rows: 0...0, columns: 0...0, text: "123")], page: 12)
        page.append([], page: 12)
        page.append([Cell(rows: 0...0, columns: 0...64, text: "123")], page: 12)
        XCTAssertEqual(page.tables.map(\.number), [1, 3])
        XCTAssertEqual(page.omissions.map(\.page), [12, 12, 12, 12])
        XCTAssertEqual(page.omissions.map(\.number), [2, 4, 5, 6])
        XCTAssertEqual(page.omissions.map(\.reason), [.dimensions, .columns, .empty, .dimensions])
    }

    func testConflictingSpansRequireExplicitRepairInEitherOrder() throws {
        let a = Cell(rows: 0...0, columns: 0...1, text: "支出")
        let b = Cell(rows: 0...0, columns: 0...2, text: "支出")
        let other = Cell(rows: 1...1, columns: 0...2, text: "合计")
        for cells in [[a,b,other], [b,a,other]] {
            var table = try XCTUnwrap(ExtractedTable.structured(cells, page: 1, number: 1))
            XCTAssertEqual(table.conflictingMerges, [Position(row: 0, column: 0)])
            XCTAssertNil(ExtractedTable.joined([table,table]))
            let folder = try directory()
            XCTAssertThrowsError(try ExcelWorkbook.write([table], into: folder))
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
            table.correct(Position(row: 0, column: 1), to: "-123.45")
            table.unmergeConflicts()
            let xml = try worksheet(table)
            XCTAssertTrue(xml.contains(#"<mergeCells count="1"><mergeCell ref="A2:C2"/></mergeCells>"#))
            XCTAssertTrue(xml.contains("<v>-123.45</v>"))
            XCTAssertTrue(xml.contains("支出"))
        }
    }

    func testOverlapsAtDifferentAnchorsKeepAllCorrections() throws {
        let a = Cell(rows: 0...1, columns: 0...1, text: "退款")
        let b = Cell(rows: 1...2, columns: 1...2, text: "-12.90")
        var table = try XCTUnwrap(ExtractedTable.structured([a,b,a], page: 1, number: 1))
        XCTAssertEqual(table.conflictingMerges.count, 2)
        table.unmergeConflicts()
        XCTAssertTrue(table.merged.isEmpty)
        XCTAssertEqual(table.rows[0][0], "退款")
        XCTAssertEqual(table.rows[1][1], "-12.90")
    }

    func testAlternateFootprintsAndSingleCellDisagreementsCannotHideOverlaps() throws {
        let short = Cell(rows: 0...0, columns: 0...1, text: "A")
        let long = Cell(rows: 0...0, columns: 0...2, text: "A")
        let right = Cell(rows: 0...0, columns: 2...3, text: "B")
        for input in [[short,long,right], [right,long,short]] {
            var table = try XCTUnwrap(ExtractedTable.structured(input, page: 1, number: 1))
            XCTAssertEqual(table.conflictingMerges.count, 2)
            table.unmergeConflicts()
            XCTAssertTrue(table.merged.isEmpty)
            XCTAssertEqual(table.rows, [["A", "", "B", ""]])
        }
        let single = Cell(rows: 0...0, columns: 0...0, text: "A")
        let grid = try XCTUnwrap(ExtractedTable.structured([single,short], page: 1, number: 1))
        XCTAssertEqual(grid.conflictingMerges, [Position(row: 0, column: 0)])
    }

    func testJoinComparesHorizontalSpansIndependentlyOfObservationOrder() throws {
        let a = Cell(rows: 0...0, columns: 0...1, text: "万")
        let b = Cell(rows: 0...0, columns: 3...4, text: "元")
        let c = Cell(rows: 0...0, columns: 0...2, text: "万")
        let body = Cell(rows: 1...1, columns: 2...2, text: "100")
        let first = try XCTUnwrap(ExtractedTable.structured([a,b,body], page: 1, number: 1))
        let reordered = try XCTUnwrap(ExtractedTable.structured([b,a,body], page: 2, number: 1))
        let mismatch = try XCTUnwrap(ExtractedTable.structured([b,c,body], page: 3, number: 1))
        XCTAssertEqual(first.rows, mismatch.rows)
        XCTAssertNil(ExtractedTable.joined([first,mismatch]))
        XCTAssertNil(ExtractedTable.joined([mismatch,first]))
        XCTAssertEqual(ExtractedTable.joined([first,reordered])?.rows.count, 3)
    }

    func testConflictingReadingsSurviveJoinAndExplicitCorrectionWins() throws {
        let header = Cell(rows: 0...0, columns: 0...1, text: "金额")
        let price = Cell(rows: 1...1, columns: 1...1, text: "17.25", confidence: 0.35)
        let other = Cell(rows: 1...1, columns: 1...1, text: "-17.25", confidence: 0.99)
        let one = try XCTUnwrap(ExtractedTable.structured([header,other], page: 1, number: 1))
        let two = try XCTUnwrap(ExtractedTable.structured([header,price,other,other], page: 2, number: 1))
        var joined = try XCTUnwrap(ExtractedTable.joined([one,two]))
        let cell = Position(row: 2, column: 1)
        XCTAssertEqual(joined.flagged, [cell])
        XCTAssertEqual(joined.readings[cell], ["17.25","-17.25"])
        joined.correct(cell, to: "-17.25")
        XCTAssertTrue(joined.flagged.isEmpty)
        XCTAssertTrue(joined.readings.isEmpty)
        XCTAssertFalse(try worksheet(joined).contains("<v>17.25</v>"))
    }
}
