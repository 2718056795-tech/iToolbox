import XCTest
@testable import ToolboxCore

final class ExtractedTableTests: XCTestCase {
    func testMergedCellsAndLimits() throws {
        let cell = ExtractedTable.Cell(rows: 0...0, columns: 0...1, text: "价格")
        let result = try XCTUnwrap(ExtractedTable.structured([
            cell, cell, .init(rows: 1...1, columns: 1...1, text: "3")
        ], page: 2, number: 3))
        XCTAssertEqual(result.rows, [["价格", ""], ["", "3"]])
        XCTAssertFalse(result.estimated)
        for end in [64, Int.max] {
            XCTAssertNil(ExtractedTable.structured([.init(rows: 0...1, columns: 0...end, text: "A")], page: 1, number: 1))
        }
    }

    func testPositionBasedRowsAndReceiptFallback() {
        func word(_ text: String, _ x: CGFloat, _ y: CGFloat) -> ExtractedTable.Fragment {
            .init(bounds: CGRect(x: x, y: y, width: 0.12, height: 0.08), text: text)
        }
        let grid = ExtractedTable.estimate([
            word("10", 0.81, 0.3), word("数量", 0.4, 0.7), word("茶", 0.1, 0.31),
            word("价格", 0.8, 0.71), word("名称", 0.1, 0.7)
        ], page: 1)
        XCTAssertEqual(grid?.rows, [["名称", "数量", "价格"], ["茶", "", "10"]])
        let title = word("超市", 0.4, 0.9)
        XCTAssertNil(ExtractedTable.estimate([title], page: 1))
        XCTAssertEqual(ExtractedTable.estimate([title, word("茶 9.8", 0.1, 0.7), word("牛奶 ¥6", 0.1, 0.5)], page: 1)?.rows,
                       [["超市", ""], ["茶", "9.8"], ["牛奶", "¥6"]])
    }

    func testExcelCSVEditsAndFormulaProtection() {
        var table = ExtractedTable(page: 1, number: 1, estimated: false,
                                   rows: [["old", "\t=1+1", "+SUM(A1)", "-1.25", "@bad", "＝2"]])
        table.rows[0][0] = "甲,\"乙\"\n丙"
        XCTAssertEqual(String(decoding: table.csv(), as: UTF8.self),
                       "\u{feff}\"甲,\"\"乙\"\"\n丙\",\"'\t=1+1\",\"'+SUM(A1)\",\"-1.25\",\"'@bad\",\"'＝2\"\r\n")
    }
}

extension ExtractedTableTests {
    func testJoinRetainsRepeatedBodyRowsAndOffsetsSpans() throws {
        let one = ExtractedTable(page:1,number:1,estimated:false,rows:[["编号","金额"],["00002","-9.50"]])
        var two = ExtractedTable(page:2,number:1,estimated:false,
            rows:[["编号","金额"],["00002","-9.50"],["合计",""]],
            merged:[.init(rows:2...2,columns:0...1,text:"合计")])
        let combined = try XCTUnwrap(ExtractedTable.joined([one,two]))
        XCTAssertEqual(combined.rows.count,4)
        XCTAssertEqual(combined.rows[1],combined.rows[2])
        XCTAssertEqual(combined.merged[0].rows,3...3)
        two.rows[0][1] = "数量"
        XCTAssertNil(ExtractedTable.joined([one,two]))
        XCTAssertNil(ExtractedTable.joined(Array(repeating:one,count:501)))
    }
}

extension ExtractedTableTests {
    func testConfidenceFollowsCellsAndPageOffsetsWithoutEditingText() throws {
        let table = try XCTUnwrap(ExtractedTable.structured([
            .init(rows: 0...0, columns: 0...0, text: "名称", confidence: 0.97),
            .init(rows: 0...0, columns: 1...1, text: "编号"),
            .init(rows: 1...1, columns: 1...1, text: "00123", confidence: 0.6)
        ], page: 1, number: 1))
        XCTAssertEqual(table.flagged, [.init(row: 1, column: 1)])
        let joined = try XCTUnwrap(ExtractedTable.joined([table, table]))
        XCTAssertEqual(joined.flagged, [.init(row: 1, column: 1), .init(row: 2, column: 1)])
        XCTAssertEqual(joined.rows[2][1], "00123")
    }

    func testEstimatedReceiptMarksBothFieldsWhenOneLineIsUncertain() throws {
        let table = try XCTUnwrap(ExtractedTable.estimate([
            .init(bounds: CGRect(x: 0, y: 0.25, width: 1, height: 0.1), text: "牛奶 ¥6", confidence: 0.82),
            .init(bounds: CGRect(x: 0, y: 0.6, width: 1, height: 0.1), text: "咖啡 9.8", confidence: 0.42)
        ], page: 1))
        XCTAssertEqual(table.flagged, [.init(row: 0, column: 0), .init(row: 0, column: 1)])
        XCTAssertEqual(table.rows.first, ["咖啡", "9.8"])
    }
}

extension ExtractedTableTests {
    func testRepeatedVisionSpanCannotEraseOrSilentlyReplaceTheFirstAmount() throws {
        let samples = ["-17.25", "", "-71.25", "-17.25"].map {
            ExtractedTable.Cell(rows: 1...1, columns: 0...1, text: $0)
        }
        let table = try XCTUnwrap(ExtractedTable.structured(samples, page: 1, number: 1))
        XCTAssertEqual(table.rows[1], ["-17.25", ""])
        XCTAssertEqual(table.merged.count, 1)
        XCTAssertEqual(table.flagged, [.init(row: 1, column: 0)])
    }

    func testVerticalHeadingOnFirstSheetBlocksAutomaticJoinAndEstimatesSurvive() throws {
        var first = ExtractedTable(page: 1, number: 1, estimated: false, rows: [["Item", "Rate"], ["", "12%"]])
        let next = ExtractedTable(page: 2, number: 1, estimated: true, rows: [["Item", "Rate"], ["T", "1.2E-7"]])
        XCTAssertTrue(try XCTUnwrap(ExtractedTable.joined([first, next])).estimated)
        first.merged = [.init(rows: 0...1, columns: 0...0, text: "Item")]
        XCTAssertNil(ExtractedTable.joined([first, next]))
        XCTAssertNil(ExtractedTable.joined([next, first]))
    }
}
