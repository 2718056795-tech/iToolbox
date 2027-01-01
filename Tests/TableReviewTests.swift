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

    private func fragment(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                          _ height: CGFloat = 0.04) -> ExtractedTable.Fragment {
        .init(bounds: CGRect(x: x, y: y, width: width, height: height), text: text, confidence: 0.98)
    }

    private var receiptGrid: [ExtractedTable.Fragment] {
        [fragment("项目 Item", 0.05, 0.8, 0.21), fragment("金额 Amount", 0.67, 0.8, 0.23),
         fragment("茶 Tea", 0.05, 0.7, 0.14), fragment("100.00", 0.78, 0.7, 0.12)]
    }

    func testShortMinusAboveOrBelowCentreStaysWithItsRefund() throws {
        let source = receiptGrid + [fragment("退款 Refund", 0.05, 0.6, 0.2), fragment("17.25", 0.8, 0.6, 0.1)]
        let amount = Position(row: 2, column: 1)
        for offset in [-0.009, -0.005, -0.004, 0, 0.004, 0.009] as [CGFloat] {
            let mark = fragment("−", 0.77, 0.617 + offset, 0.023, 0.006)
            let table = try XCTUnwrap(ExtractedTable.estimate([mark] + source.reversed(), page: 1))
            XCTAssertEqual(table.rows, [["项目 Item", "金额 Amount"], ["茶 Tea", "100.00"], ["退款 Refund", "-17.25"]])
            XCTAssertTrue(table.flagged.contains(amount))
            XCTAssertEqual(table.readings[amount], ["− 17.25"])
            XCTAssertTrue(try worksheet(table).contains(#"<c r="B3" s="2" t="n"><v>-17.25</v>"#))
        }
    }

    func testSplitGroupingAndDecimalDoNotInventColumns() throws {
        for (left, right, expected) in [("1,", "234.56", "1234.56"), ("1", ",234.56", "1234.56"),
                                        ("12", ".50", "12.50"), ("12.", "50", "12.50")] {
            let items = [fragment("电脑 Laptop", 0.05, 0.6, 0.16), fragment(left, 0.73, 0.6, 0.04),
                         fragment(right, 0.774, 0.6, 0.126)]
            var table = try XCTUnwrap(ExtractedTable.estimate(receiptGrid + items, page: 1))
            XCTAssertEqual(table.rows, [["项目 Item", "金额 Amount"], ["茶 Tea", "100.00"], ["电脑 Laptop", expected]])
            let amount = Position(row: 2, column: 1)
            XCTAssertEqual(table.readings[amount], [left + " " + right])
            XCTAssertTrue(table.flagged.contains(amount))
            XCTAssertTrue(try worksheet(table).contains(#"<c r="B3" s="2" t="n"><v>\#(expected)</v>"#))
            table.correct(amount, to: "−9.00")
            XCTAssertTrue(table.readings.isEmpty)
            XCTAssertTrue(try worksheet(table).contains("<v>-9.00</v>"))
        }
    }

    func testSeveralSplitAmountsUseOneLayoutAndKeepRawReadings() throws {
        let refund = [fragment("退款", 0.05, 0.6, 0.2), fragment("−", 0.77, 0.612, 0.023, 0.006),
                      fragment("17.25", 0.8, 0.6, 0.10)]
        let sale = [fragment("电脑", 0.05, 0.5, 0.16), fragment("1,", 0.73, 0.5, 0.04),
                    fragment("234.56", 0.774, 0.5, 0.126)]
        let mixed = try XCTUnwrap(ExtractedTable.estimate(sale + receiptGrid + refund, page: 1))
        XCTAssertEqual(mixed.width, 2)
        XCTAssertEqual(Array(mixed.rows.suffix(2)), [["退款", "-17.25"], ["电脑", "1234.56"]])
        XCTAssertEqual(mixed.readings[Position(row: 2, column: 1)], ["− 17.25"])
        XCTAssertEqual(mixed.readings[Position(row: 3, column: 1)], ["1, 234.56"])

        let single = try receipt(["电脑 1, 234.56", "配件 12 .50", "编号 01, 234.56"])
        XCTAssertEqual(single.rows, [["电脑", "1234.56"], ["配件", "12.50"], ["编号 01, 234.56", ""]])
        XCTAssertEqual(single.readings[Position(row: 0, column: 1)], ["电脑 1, 234.56"])
        XCTAssertEqual(single.readings[Position(row: 1, column: 1)], ["配件 12 .50"])
        XCTAssertEqual(single.readings[Position(row: 2, column: 1)], ["编号 01, 234.56"])
    }

    func testTightQuantityColumnAndDistantOrUnprovenFragmentsStaySeparate() throws {
        let header = [fragment("名称", 0.05, 0.9, 0.1), fragment("数量", 0.73, 0.9, 0.04),
                      fragment("单价", 0.78, 0.9, 0.12)]
        let price = fragment("234.56", 0.774, 0.6, 0.126)
        let name = fragment("配件", 0.05, 0.6, 0.1)
        let sign = fragment("−", 0.74, 0.612, 0.03, 0.006)
        let independent = try XCTUnwrap(ExtractedTable.estimate(header + receiptGrid + [name, sign, price], page: 1))
        XCTAssertEqual(independent.rows.last, ["配件", "−", "234.56"])
        XCTAssertEqual(independent.readings[Position(row: 3, column: 2)], ["− 234.56"])
        for item in [fragment("1", 0.73, 0.6, 0.04), fragment("1,", 0.53, 0.6, 0.04),
                     fragment("01,", 0.73, 0.6, 0.04)] {
            let table = try XCTUnwrap(ExtractedTable.estimate(receiptGrid + [name, item, price], page: 1))
            XCTAssertEqual(table.rows.last, ["配件", item.text, "234.56"])
            XCTAssertFalse(table.readings.isEmpty)
        }
        let noLayout = try XCTUnwrap(ExtractedTable.estimate([name, sign, price], page: 1))
        XCTAssertEqual(noLayout.rows, [["配件", "−", "234.56"]])
        XCTAssertFalse(noLayout.readings.isEmpty)
    }

    func testAttachedSignIncludingCurrencyRequiresReviewInBothLayoutsAndReceipts() throws {
        for label in ["退款−", "退款-", "退款－", "退货-￥", "折扣−¥", "退货− ￥"] {
            let cells = [Cell(rows: 0...0, columns: 0...0, text: label),
                         Cell(rows: 0...0, columns: 1...1, text: "17.25")]
            let grid = try XCTUnwrap(ExtractedTable.structured(cells, page: 1, number: 1))
            let line = [fragment(label, 0.05, 0.6, 0.2), fragment("17.25", 0.8, 0.6, 0.1)]
            let estimated = try XCTUnwrap(ExtractedTable.estimate(line, page: 1))
            for table in [grid, estimated] {
                XCTAssertEqual(table.rows, [[label, "17.25"]])
                XCTAssertEqual(table.flagged.count, 2)
                XCTAssertEqual(table.readings[Position(row: 0, column: 1)], [label + " 17.25"])
            }
            let source = label + " 17.25"
            let lines = try receipt([source, "咖啡 Coffee 100.00"])
            XCTAssertEqual(lines.rows.first, [source, ""])
            XCTAssertEqual(lines.readings[Position(row: 0, column: 1)], [source])
        }
        let receiptWithCurrency = try receipt(["退款− ￥17.25", "咖啡 Coffee 100.00"])
        XCTAssertEqual(receiptWithCurrency.rows.first, ["退款− ￥17.25", ""])
        XCTAssertEqual(receiptWithCurrency.readings[Position(row: 0, column: 1)], ["退款− ￥17.25"])
    }

    func testMinusBetweenTwoPricesDoesNotChooseEitherRow() throws {
        let stacked = [fragment("上", 0.05, 0.63, 0.10), fragment("21.00", 0.80, 0.63, 0.10),
                       fragment("下", 0.05, 0.60, 0.10), fragment("17.25", 0.80, 0.60, 0.10),
                       fragment("−", 0.77, 0.633, 0.023, 0.004)]
        let result = try XCTUnwrap(ExtractedTable.estimate(receiptGrid + stacked, page: 1))
        let values = result.rows.suffix(2).flatMap { $0 }.filter { !$0.isEmpty }
        XCTAssertEqual(values, ["上", "−", "21.00", "下", "17.25"])
        XCTAssertFalse(result.readings.isEmpty)
        XCTAssertFalse(try worksheet(result).contains("<v>-"))
    }

    func testAnOccupiedNarrowColumnIsEvidenceAgainstJoiningTheDash() throws {
        let quantities = [fragment("买入", 0.05, 0.6, 0.10), fragment("2", 0.77, 0.6, 0.023),
                          fragment("21.00", 0.80, 0.6, 0.10), fragment("退回", 0.05, 0.5, 0.10),
                          fragment("−", 0.77, 0.512, 0.023, 0.006), fragment("17.25", 0.80, 0.5, 0.10)]
        let table = try XCTUnwrap(ExtractedTable.estimate(receiptGrid + quantities, page: 1))
        XCTAssertEqual(Array(table.rows.suffix(2)), [["买入", "2", "21.00"], ["退回", "−", "17.25"]])
        XCTAssertEqual(table.readings[Position(row: 3, column: 2)], ["− 17.25"])
    }

    func testStructuredSplitAndAmbiguousSeparatorsRemainEditable() throws {
        let cells = [Cell(rows: 0...0, columns: 0...0, text: "1,"),
                     Cell(rows: 0...0, columns: 1...1, text: "234.56"),
                     Cell(rows: 1...1, columns: 0...0, text: "编号"),
                     Cell(rows: 1...1, columns: 1...1, text: "1,024")]
        var table = try XCTUnwrap(ExtractedTable.structured(cells, page: 1, number: 1))
        XCTAssertEqual(table.rows, [["1,", "234.56"], ["编号", "1,024"]])
        XCTAssertEqual(table.readings[Position(row: 0, column: 1)], ["1, 234.56"])
        let ambiguous = Position(row: 1, column: 1)
        XCTAssertEqual(table.readings[ambiguous], ["1,024"])
        table.correct(ambiguous, to: "1,024.00")
        XCTAssertNil(table.readings[ambiguous])
        XCTAssertTrue(try worksheet(table).contains("<v>1024.00</v>"))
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
