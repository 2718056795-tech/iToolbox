import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import XCTest
@testable import ToolboxCore

final class ExcelWorkbookTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func part(_ archive: Data, _ name: String) throws -> String {
        let xml = try OfficeText.archiveMember(archive, name: name)
        let parser = XMLParser(data: xml)
        XCTAssertTrue(parser.parse(), name)
        return String(decoding: xml, as: UTF8.self)
    }

    func testKeepMergedCellsUnlessUserEditsCoveredValue() throws {
        let cells = [
            ExtractedTable.Cell(rows:0...0,columns:0...1,text:"发票"),
            ExtractedTable.Cell(rows:1...1,columns:0...0,text:"00001234"),
            ExtractedTable.Cell(rows:1...1,columns:1...1,text:"-123.45")
        ]
        var grid = try XCTUnwrap(ExtractedTable.structured(cells+[cells[0]], page:1,number:1))
        func sheet(_ grid:ExtractedTable) throws -> String {
            let file = try ExcelWorkbook.write([grid],into:directory())
            return try part(Data(contentsOf:file),"xl/worksheets/sheet1.xml")
        }
        let first = try sheet(grid)
        XCTAssertTrue(first.contains(#"<mergeCells count="1"><mergeCell ref="A1:B1"/>"#))
        XCTAssertTrue(first.contains("00001234"))
        XCTAssertTrue(first.contains("-123.45"))
        grid.rows[0][1] = "已校正"
        XCTAssertFalse(try sheet(grid).contains("<mergeCells"))
        XCTAssertTrue(try sheet(grid).contains("已校正"))
    }

    func testSheetOrderReferencesAndEdits() throws {
        var row = Array(repeating: "", count: 64)
        row[0] = "咖啡 ☕️"
        row[25] = "列 Z"
        row[26] = "列 AA"
        row[63] = "列 BL"
        var first = ExtractedTable(page: 18, number: 2, estimated: false, rows: [row])
        first.rows[0][0] = "奶茶"
        let second = ExtractedTable(page: 2, number: 1, estimated: true, rows: [["苹果", "9"]])
        let url = try ExcelWorkbook.write([first, second, first], into: directory())
        XCTAssertEqual(url.pathExtension, "xlsx")
        let data = try Data(contentsOf: url)
        let book = try part(data, "xl/workbook.xml")
        XCTAssertTrue(book.contains(#"name="第18页-表2" sheetId="1" r:id="rId1""#))
        XCTAssertTrue(book.contains(#"name="第2页-表1" sheetId="2" r:id="rId2""#))
        XCTAssertTrue(book.contains(#"name="工作表3""#))
        let sheet = try part(data, "xl/worksheets/sheet1.xml")
        XCTAssertTrue(sheet.contains("奶茶"))
        XCTAssertFalse(sheet.contains("咖啡"))
        for reference in ["Z1", "AA1", "BL1"] { XCTAssertTrue(sheet.contains("r=\"\(reference)\"")) }
        XCTAssertTrue(try part(data, "xl/worksheets/sheet2.xml").contains("苹果"))
        XCTAssertEqual(sheet, try part(data, "xl/worksheets/sheet3.xml"))
        XCTAssertTrue(try part(data, "xl/styles.xml").contains(#"formatCode="0.00""#))
        XCTAssertTrue(try part(data, "_rels/.rels").contains("xl/workbook.xml"))
        XCTAssertTrue(try part(data, "xl/_rels/workbook.xml.rels").contains("worksheets/sheet2.xml"))
        XCTAssertTrue(try part(data, "[Content_Types].xml").contains("/xl/worksheets/sheet3.xml"))
    }

    func testNumericPrecisionIdentifiersAndNoFormulaEvaluation() throws {
        let values = ["0", "-8", "36.50", "0.12345678901234", "123456789012345",
                      "1234567890123456", "00008", "+8621", "1,024", "2020-12-01",
                      "=1+1", "\t@SUM(A1)", " +5", "1e20", "-1*2", ".5", "3.", "-"]
        let table = ExtractedTable(page: 4, number: 2, estimated: false, rows: [values])
        let url = try ExcelWorkbook.write([table], into: directory())
        XCTAssertEqual(url.lastPathComponent, "第4页-表2.xlsx")
        let xml = try part(Data(contentsOf: url), "xl/worksheets/sheet1.xml")
        for number in values.prefix(5) { XCTAssertTrue(xml.contains("<v>\(number)</v>")) }
        XCTAssertTrue(xml.contains(#"s="2" t="n"><v>36.50</v>"#))
        for text in values.dropFirst(5) {
            XCTAssertTrue(xml.contains("t=\"inlineStr\"><is><t xml:space=\"preserve\">\(text)</t>"), text)
        }
        XCTAssertFalse(xml.contains("<f>"))
    }

    func testGroupedDecimalsAndUnicodeMinusKeepCentsAndUseNumericCells() throws {
        let values = ["1,234.50", "-1,000.00", "36.00", "−17.25", "－8.50", "﹣1,234,567.80"]
        let expected = ["1234.50", "-1000.00", "36.00", "-17.25", "-8.50", "-1234567.80"]
        let cells = values.enumerated().map { i, text in
            ExtractedTable.Cell(rows: i...i, columns: 1...1, text: text, confidence: 0.99)
        }
        let table = try XCTUnwrap(ExtractedTable.structured(cells, page: 1, number: 1))
        XCTAssertEqual(table.rows.map { $0[1] }, values)
        XCTAssertTrue(table.readings.isEmpty)
        let url = try ExcelWorkbook.write([table], into: directory())
        let xml = try part(Data(contentsOf: url), "xl/worksheets/sheet1.xml")
        for (i, value) in expected.enumerated() {
            XCTAssertTrue(xml.contains(#"<c r="B\#(i+1)" s="2" t="n"><v>\#(value)</v></c>"#), value)
        }
        XCTAssertEqual(String(decoding: table.csv(), as: UTF8.self),
                       "\u{feff}" + expected.map { "\"\",\"\($0)\"\r\n" }.joined())
    }

    func testMalformedGroupsExcessPrecisionAndFormulaSuffixesAreNeverRewrittenAsNumbers() throws {
        let values = ["1,024", "1,23.00", "1,234.5.0", "1.234,56", "001,234.00", "0,123.00",
                      "−0001", "12,345,678,901,234.56", "+1,234.00", "1,000.00%", "1,000.00E2",
                      "-1,000.00+2", "－1,000.00/2", "=1,000.00", "−-1.00", "-1,000.00\n"]
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [values])
        let url = try ExcelWorkbook.write([table], into: directory())
        let xml = try part(Data(contentsOf: url), "xl/worksheets/sheet1.xml")
        XCTAssertFalse(xml.contains("<f>"))
        XCTAssertFalse(xml.contains("<v>"))
        for text in values {
            XCTAssertTrue(xml.contains("t=\"inlineStr\"><is><t xml:space=\"preserve\">\(text)</t>"), text)
        }
        let csv = String(decoding: table.csv(), as: UTF8.self)
        for text in ["+1,234.00", "-1,000.00+2", "－1,000.00/2", "=1,000.00"] {
            XCTAssertTrue(csv.contains("\"'\(text)\""))
        }
    }

    func testRatesAndScientificNotationCanBecomeNumbersOnlyByExplicitChoice() throws {
        let cells = ["12.50%", "−3.0％", "1.2E-7", "-2.00e+05", "5E−3", "0%", "1.0e6"]
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [cells])
        let plain = try Data(contentsOf: ExcelWorkbook.write([table], into: directory()))
        let literal = try part(plain, "xl/worksheets/sheet1.xml")
        XCTAssertFalse(literal.contains("<v>"))
        for text in cells { XCTAssertTrue(literal.contains(">\(text)</t>")) }
        let book = try Data(contentsOf: ExcelWorkbook.write([table], into: directory(), calculateFormattedNumbers: true))
        let xml = try part(book, "xl/worksheets/sheet1.xml")
        let styles = try part(book, "xl/styles.xml")
        let expected = [(17, "12.50E-2"), (16, "-3.0E-2"), (31, "1.2E-7"), (32, "-2.00E+5"),
                        (30, "5E-3"), (15, "0E-2"), (31, "1.0E+6")]
        for (style, value) in expected {
            XCTAssertTrue(xml.contains("s=\"\(style)\" t=\"n\"><v>\(value)</v>"), value)
        }
        XCTAssertTrue(styles.contains(#"<cellXfs count="45">"#))
        XCTAssertTrue(styles.contains(#"formatCode="0.00%""#))
        XCTAssertTrue(styles.contains(#"formatCode="0.0E+00""#))
        XCTAssertEqual(table.rows, [cells])
    }

    func testExtendedNumbersKeepCodesOutOfRangeValuesAndExpressionsLiteral() throws {
        let cells = ["1E12", "03E-8", "9.99e+308", "2.5E-310", "0.1e-4", "1..2e+7", "1.5e", "1.5e+",
                     "1e-3e4", "=3%", "-12%+1", "12%%", "1%2", "12,500.00%", "000123%", "12% ",
                     "1234567890123456%", "1.234567890123456e-1", "1.0E-1/2", "2.00e+04\n", "1.0e@",
                     "3.0E+2+4", "=A1/100", "1e=3", "1e-01%", "500", "12001230000000000"]
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [cells])
        let book = try Data(contentsOf: ExcelWorkbook.write([table], into: directory(), calculateFormattedNumbers: true))
        let xml = try part(book, "xl/worksheets/sheet1.xml")
        for text in cells where text != "500" {
            XCTAssertTrue(xml.contains(">\(text)</t>"), text)
        }
        XCTAssertEqual(xml.components(separatedBy: "<v>").count, 2)
        XCTAssertTrue(xml.contains("<v>500</v>"))
        XCTAssertFalse(xml.contains("<f>"))
    }

    func testCurrencyRequiresOptInAndKeepsItsDisplayAndPrecisionAcrossSheets() throws {
        let values = ["$1,234.50", "−¥20.00", "￥-19.99", "€ 0.03", "£ 12,345.60", "$9,876.54"]
        let first = ExtractedTable(page: 1, number: 1, estimated: false, rows: [values])
        let next = ExtractedTable(page: 2, number: 1, estimated: false, rows: [["$1,234.50", "12.5%", "1.2E-7"]])
        let plain = try Data(contentsOf: ExcelWorkbook.write([first], into: directory()))
        let literal = try part(plain, "xl/worksheets/sheet1.xml")
        XCTAssertFalse(literal.contains("<v>"))
        for text in values { XCTAssertTrue(literal.contains(">\(text)</t>")) }
        let csv = String(decoding: first.csv(), as: UTF8.self)
        XCTAssertTrue(csv.contains(#""$1,234.50""#))
        let data = try Data(contentsOf: ExcelWorkbook.write([first, next], into: directory(),
                                                            calculateFormattedNumbers: true))
        let sheet = try part(data, "xl/worksheets/sheet1.xml")
        let styles = try part(data, "xl/styles.xml")
        let numbers = [(45, "1234.50"), (46, "-20.00"), (47, "-19.99"), (48, "0.03"), (49, "12345.60"), (45, "9876.54")]
        for (style, number) in numbers {
            XCTAssertTrue(sheet.contains("s=\"\(style)\" t=\"n\"><v>\(number)</v>"))
        }
        XCTAssertTrue(styles.contains(#"<cellXfs count="50">"#))
        XCTAssertTrue(styles.contains("&quot;$&quot;#,##0.00;-&quot;$&quot;#,##0.00"))
        XCTAssertTrue(styles.contains("&quot;￥&quot;0.00;&quot;￥&quot;-0.00"))
        XCTAssertTrue(styles.contains("&quot;€ &quot;0.00;-&quot;€ &quot;0.00"))
        let other = try part(data, "xl/worksheets/sheet2.xml")
        XCTAssertTrue(other.contains(#"s="45" t="n"><v>1234.50</v>"#))
        XCTAssertTrue(other.contains(#"s="16" t="n"><v>12.5E-2</v>"#))
        XCTAssertTrue(other.contains(#"s="31" t="n"><v>1.2E-7</v>"#))
        XCTAssertEqual(first.rows, [values])
        XCTAssertEqual(String(decoding: first.csv(), as: UTF8.self), csv)
    }

    func testCurrencyDoesNotCoerceAmbiguousAmountsCodesOrFormulaLikeText() throws {
        let values = ["$000123.45", "$1,20", "￥1,23.00", "$1,000", "-$-2.00", "$--2.00", "¥+4.00",
                      "-$0.00", "￥-0.00", "$  1.00", "$12345678901234.56", "£1.234", "10.00€", "$1.2",
                      "$1.00%", "$2.00e+10", "=$4.00", "$1.00+2", "-$2.00/2", "$5.00\n", "$9.00@", "USD 1.00",
                      "$1.00\"&", "€1.00;[Red]", "$1.00</t>", "€１.００", "€1.000,00", "$1.00\u{200B}"]
        let sample = ExtractedTable(page: 1, number: 1, estimated: false, rows: [values])
        let data = try Data(contentsOf: ExcelWorkbook.write([sample], into: directory(), calculateFormattedNumbers: true))
        let xml = try part(data, "xl/worksheets/sheet1.xml")
        XCTAssertEqual(xml.components(separatedBy: "t=\"inlineStr\"").count - 1, values.count)
        XCTAssertFalse(xml.contains("<v>"))
        XCTAssertFalse(xml.contains("<f>"))
        XCTAssertTrue(try part(data, "xl/styles.xml").contains(#"<cellXfs count="45">"#))
    }

    func testCurrencyStyleCountIsBoundedAndRepeatedAmountsReuseTheSameStyle() throws {
        var rows = [[String]]()
        for s in "¥￥$€£₩₹₽₺₫฿₱" {
            for gap in ["", " "] {
                let start = String(s) + gap
                rows.append([start + "12.34", start + "-12.34", start + "1,234.56", start + "-1,234.56"])
            }
        }
        let sheet = ExtractedTable(page: 1, number: 1, estimated: false, rows: rows + rows)
        let data = try Data(contentsOf: ExcelWorkbook.write([sheet], into: directory(), calculateFormattedNumbers: true))
        let xml = try part(data, "xl/worksheets/sheet1.xml")
        XCTAssertEqual(xml.components(separatedBy: "<v>").count - 1, 192)
        let styles = try part(data, "xl/styles.xml")
        XCTAssertTrue(styles.contains(#"<cellXfs count="141">"#))
        XCTAssertTrue(styles.contains(#"<numFmts count="140">"#))
        XCTAssertTrue(xml.contains(#"s="140" t="n"><v>-1234.56</v>"#))
    }

    func testInlineStringsAndInvalidXMLControls() throws {
        let table = ExtractedTable(page: 1, number: 1, estimated: true,
                                   rows: [[" A & B\n<name> 🍵\r", "_x0041_\u{1}", "</t><f>1</f>"]])
        let xml = try part(Data(contentsOf: ExcelWorkbook.write([table], into: directory())), "xl/worksheets/sheet1.xml")
        XCTAssertTrue(xml.contains(" A &amp; B\n&lt;name&gt; 🍵&#13;"))
        XCTAssertTrue(xml.contains("_x005F_x0041__x0001_"))
        XCTAssertTrue(xml.contains("&lt;/t&gt;&lt;f&gt;1&lt;/f&gt;"))
        XCTAssertFalse(xml.contains("<f>"))
    }

    func testFailureLeavesNoPartialWorkbookOrOverwrittenFile() throws {
        let dir = try directory()
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [["旧值", "1"]])
        var edited = table
        edited.rows[0][0] = String(repeating: "A", count: 32_768)
        XCTAssertThrowsError(try ExcelWorkbook.write([], into: dir))
        XCTAssertThrowsError(try ExcelWorkbook.write([table, edited], into: dir)) { error in
            XCTAssertTrue(error.localizedDescription.contains("A1"))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        let file = try ExcelWorkbook.write([table], into: dir)
        let original = try Data(contentsOf: file)
        edited.rows[0][0] = "新值"
        XCTAssertThrowsError(try ExcelWorkbook.write([edited], into: dir))
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [file.lastPathComponent])
    }

    func testCancellationDoesNotPublishWorkbook() async throws {
        let dir = try directory()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let table = ExtractedTable(page: 1, number: 1, estimated: true, rows: [["A", "B"]])
            return try ExcelWorkbook.write([table], into: dir)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }
}

extension ExcelWorkbookTests {
    func testDuplicateOverlapAndDegenerateRangesDoNotDamageSheet() throws {
        let span = ExtractedTable.Cell(rows: 0...0, columns: 0...1, text: "Area")
        let original = ExtractedTable(page: 1, number: 1, estimated: false,
            rows: [["Area", "", ""], ["000123", "1.2E-7", "-17.25"]],
            merged: [span, span, .init(rows: 0...0, columns: 1...2, text: ""),
                     .init(rows: 1...1, columns: 1...1, text: ""),
                     .init(rows: 0...Int.max, columns: 1...2, text: "")])
        let output = try ExcelWorkbook.write([original], into: directory())
        let xml = try part(Data(contentsOf: output), "xl/worksheets/sheet1.xml")
        XCTAssertTrue(xml.contains("<mergeCells count=\"1\"><mergeCell ref=\"A1:B1\"/></mergeCells>"))
        XCTAssertTrue(xml.contains("000123"))
        XCTAssertTrue(xml.contains("1.2E-7"))
        XCTAssertTrue(xml.contains("-17.25"))
    }
}
