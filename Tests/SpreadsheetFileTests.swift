import Foundation
import XCTest
@testable import ToolboxCore

final class SpreadsheetFileTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { if let root { try FileManager.default.removeItem(at: root) } }

    private func file(_ name: String, _ bytes: Data) throws -> URL {
        let result = root.appendingPathComponent(name)
        try bytes.write(to: result, options: .withoutOverwriting)
        return result
    }

    func testFilterLimitsAndTemporaryExtension() throws {
        let kind = ImportFormat.spreadsheetFiles
        XCTAssertTrue(kind.supportsDocumentCopy)
        XCTAssertEqual(try kind.importName(for: root.appendingPathComponent("Test.CSV.tmp")).lastPathComponent, "Test.CSV")
        for ext in ["XLSX", "csv", "TsV"] {
            let source = root.appendingPathComponent("file." + ext)
            XCTAssertTrue(kind.accepts(source))
            XCTAssertEqual(kind.megabyteLimit(for: source), ext == "XLSX" ? 16 : 4)
        }
        for ext in ["xls", "xlsm", "docx", "txt", "pdf", "png", "tmp"] {
            XCTAssertFalse(kind.accepts(root.appendingPathComponent("a." + ext)))
        }
        XCTAssertFalse(ImportFormat.tableSources.accepts(root.appendingPathComponent("data.csv")))
    }

    func testEscapesEmbeddedQuotesEmptyRowsAndTSV() throws {
        let csv = try file("a.csv", Data("\u{feff}ID,Name,Amount\r\n\r\n01,\"张,三 \"\"A\"\"\r\nB\",-1.05\r\n002,\r\n".utf8))
        let tab = try file("b.tsv", Data([255,254]) + Data(try XCTUnwrap("A\tB\n2\t中文".data(using: .utf16LittleEndian))))
        let selection = try SpreadsheetFiles.read([csv, tab])
        XCTAssertEqual(selection.labels, ["a.csv","b.tsv"])
        XCTAssertEqual(selection.tables.map(\.page), [1,2])
        XCTAssertEqual(selection.tables.first?.rows, [
            ["ID","Name","Amount"], ["","",""], ["01","张,三 \"A\"\nB","-1.05"], ["002","",""]])
        XCTAssertEqual(selection.tables.last?.rows, [["A","B"], ["2","中文"]])
    }

    func testRoundTripTextPreservesNumbersAndDoesNotExecuteFormulas() throws {
        let special = ["00120", "13.50", "1,234.00", "12345678901234567890", "=2+2",
                       "-17.25", "_x0041_", "第二行\nEnglish", "🚲", "1.20E+20", " 0 "]
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [special])
        let url = try ExcelWorkbook.write([table,table], into: root, textColumns: Set(0..<64))
        let data = try Data(contentsOf: url)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("<f>"))
        let sheets = try SpreadsheetFiles.read([url]).tables
        XCTAssertEqual(sheets.map(\.rows), [[special],[special]])
        let text = try XCTUnwrap(String(data: sheets[0].csv(preserveSpelling: true), encoding: .utf8))
        XCTAssertTrue(text.contains("\"'=2+2\""))
        XCTAssertTrue(text.contains("\"1,234.00\""))
        XCTAssertTrue(text.contains("\"-17.25\""))
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    func testReadsOrdinaryNumericFormatsAndRefusesUnconvertedPercentages() throws {
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [["3.00","-12.90","0003"]])
        let url = try ExcelWorkbook.write([table], into: root)
        XCTAssertEqual(try SpreadsheetFiles.read([url]).tables.first?.rows, table.rows)
        let rate = ExtractedTable(page: 2, number: 1, estimated: false, rows: [["5.00%"]])
        let unsupported = try ExcelWorkbook.write([rate], into: root, calculateFormattedNumbers: true)
        XCTAssertThrowsError(try SpreadsheetFiles.read([url,unsupported])) { error in
            XCTAssertTrue(error.localizedDescription.contains("第 2 个文件"))
        }
    }

    func testNoPartialTablesOnInvalidInput() throws {
        let original = Data("x,y\nA,01234".utf8)
        let first = try file("first.csv", original)
        let unsupported: [(String,Data)] = [
            ("empty.csv",Data()), ("bad.xlsx",Data("not a workbook".utf8)),
            ("broken.csv",Data("id,\"unclosed\n1,a".utf8)), ("bad.tsv",Data([0,1,0])),
            ("wide.csv",Data(String(repeating: "1,", count: 64).utf8)),
            ("long.csv",Data(String(repeating: "abc\n", count: 501).utf8)),
            ("huge.csv",Data(String(repeating: "字", count: 32768).utf8))]
        for (name, bytes) in unsupported {
            let url = try file(name,bytes)
            XCTAssertThrowsError(try SpreadsheetFiles.read([first,url])) { error in
                XCTAssertTrue(error.localizedDescription.contains("第 2 个文件"), name)
                XCTAssertFalse(error.localizedDescription.contains(self.root.path))
            }
            XCTAssertEqual(try Data(contentsOf: first), original)
        }
        XCTAssertThrowsError(try SpreadsheetFiles.read(Array(repeating: first, count: 31)))
        XCTAssertThrowsError(try SpreadsheetFiles.read([]))
    }

    func testBlankLastColumnAndVisibleNamesSurviveRoundTrip() throws {
        let rows = [["ID", "Name", ""], ["01", "January", ""]]
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: rows)
        let url = try ExcelWorkbook.write([table], into: root, textColumns: Set(0..<64))
        let temp = try file(UUID().uuidString + ".csv", table.csv(preserveSpelling: true))
        let selection = try SpreadsheetFiles.read([temp, url], displayNames: ["明细.csv", "Budget.xlsx"])
        XCTAssertEqual(selection.tables.map(\.rows), [rows, rows])
        XCTAssertEqual(selection.labels.first, "明细.csv")
        XCTAssertTrue(selection.labels.last?.hasPrefix("Budget.xlsx · ") == true)
        XCTAssertEqual(try SpreadsheetFiles.read([temp], displayNames: ["image.jpeg"]).labels, ["文件 1 · CSV"])
    }

    func testLargeCSVDoesNotUseNoteLimit() throws {
        let cell = String(repeating: "Q", count: 16384)
        let csv = Data(String(repeating: cell + "\n", count: 128).utf8)
        XCTAssertGreaterThan(csv.count, 2 * 1024 * 1024)
        let file = try file("book.csv", csv)
        let first = try XCTUnwrap(SpreadsheetFiles.read([file]).tables.first)
        XCTAssertEqual(first.rows.count, 128)
        XCTAssertEqual(first.rows.last, [cell])
    }

    func testCSVStagingCleansAfterCancellationAndRefusesOverwrite() throws {
        let table = ExtractedTable(page: 1, number: 1, estimated: false,
                                   rows: [["编号", "金额"], ["010", "-1.00"], ["02", "=A1"]])
        let url = root.appendingPathComponent("output.csv")
        for stop in 1...5 {
            var count = 0
            XCTAssertThrowsError(try table.stageCSV(at: url, preserveSpelling: true) {
                count += 1
                if count == stop { throw CancellationError() }
            }) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        let expected = table.csv(preserveSpelling: true)
        XCTAssertEqual(try table.stageCSV(at: url, preserveSpelling: true), expected.count)
        XCTAssertEqual(try Data(contentsOf: url), expected)
        XCTAssertThrowsError(try table.stageCSV(at: url))
        XCTAssertEqual(try Data(contentsOf: url), expected)
    }

    func testWorksheetStructureNamespaceAndVisibility() throws {
        let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let package = "http://schemas.openxmlformats.org/package/2006"
        let entry = #"<c r="A1" t="inlineStr"><is><t>Data</t></is></c>"#
        let row = #"<row r="1">\#(entry)</row>"#
        let simple = "<sheetData>\(row)</sheetData>"
        func fixture(_ xml: String, uri: String? = nil, views: String = "", shared: String? = nil) throws -> URL {
            let url = try file(UUID().uuidString + ".xlsx", Data())
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            var zip = OfficeArchive(file: handle)
            try zip.add("[Content_Types].xml",
                #"<Types xmlns="\#(package)/content-types"><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/></Types>"#)
            try zip.add("xl/workbook.xml",
                #"<workbook xmlns="\#(main)" xmlns:rel="\#(uri ?? office)">\#(views)<sheets><sheet name="Name" sheetId="1" rel:id="rId1"/></sheets></workbook>"#)
            var stringLink = ""
            if let shared {
                stringLink = #"<Relationship Id="rId2" Type="\#(office)/sharedStrings" Target="sharedStrings.xml"/>"#
                try zip.add("xl/sharedStrings.xml", #"<sst xmlns="\#(main)"><si>\#(shared)</si></sst>"#)
            }
            try zip.add("xl/_rels/workbook.xml.rels",
                #"<Relationships xmlns="\#(package)/relationships"><Relationship Id="rId1" Type="\#(office)/worksheet" Target="worksheets/sheet1.xml"/>\#(stringLink)</Relationships>"#)
            try zip.add("xl/worksheets/sheet1.xml",
                #"<worksheet xmlns="\#(main)">\#(xml)</worksheet>"#)
            try zip.finish()
            return url
        }
        XCTAssertEqual(try SpreadsheetFiles.read([fixture(simple)]).tables.first?.rows, [["Data"]])
        XCTAssertThrowsError(try SpreadsheetFiles.read([fixture(simple, uri: "urn:unrelated")]))
        let hidden = #"<bookViews><workbookView visibility="hidden"/></bookViews>"#
        XCTAssertThrowsError(try SpreadsheetFiles.read([fixture(simple, views: hidden)]))
        let hideZeros = #"<sheetViews><sheetView workbookViewId="0" showZeros="0"/></sheetViews>"#
        let zero = #"<sheetData><row r="1"><c r="A1"><v>-0.00E+3</v></c></row></sheetData>"#
        XCTAssertThrowsError(try SpreadsheetFiles.read([fixture(hideZeros + zero)]))
        XCTAssertEqual(try SpreadsheetFiles.read([fixture(zero)]).tables.first?.rows, [["-0.00E+3"]])
        let runs = "<r><t>_x00</t></r><r><t>41_</t></r><r><t>_x0042_</t></r>"
        let rich = #"<c r="A1" t="inlineStr"><is>\#(runs)</is></c><c r="B1" t="s"><v>0</v></c>"#
        let data = try fixture(hideZeros + simple.replacingOccurrences(of: entry, with: rich), shared: runs)
        XCTAssertEqual(try SpreadsheetFiles.read([data]).tables.first?.rows, [["_x0041_B", "_x0041_B"]])
        for invalid in [
            simple + simple, "<sheetData>\(simple)</sheetData>", "<wrapper>\(simple)</wrapper>",
            #"<sheetData><row r="1" ht="0">\#(entry)</row></sheetData>"#,
            #"<sheetData><row r="1" hidden="1">\#(entry)</row></sheetData>"#,
            #"<cols><col min="1" max="1" width="0"/></cols>"# + simple,
            #"<sheetData><row r="1"><c r="A1">\#(simple)</c></row></sheetData>"#,
            #"<dimension ref="A1:D100000"/>"# + simple
        ] {
            let url = try fixture(invalid)
            XCTAssertThrowsError(try SpreadsheetFiles.read([url]), invalid)
        }
    }

    func testGeneralStyleAndCalcPreferenceAreNarrowExceptions() throws {
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let package = "http://schemas.openxmlformats.org/package/2006"
        let pref = #"<x:extCalcPr xmlns:x="http://schemas.libreoffice.org/" stringRefSyntax="ExcelA1"/>"#
        func generate(_ preference: String, _ format: String = "General",
                      _ content: String = "<v>123</v>") throws -> URL {
            let url = try file(UUID().uuidString + ".xlsx", Data())
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            var zip = OfficeArchive(file: handle)
            try zip.add("[Content_Types].xml",
                #"<Types xmlns="\#(package)/content-types"><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/></Types>"#)
            try zip.add("xl/workbook.xml",
                #"<workbook xmlns="\#(main)" xmlns:r="\#(office)"><sheets><sheet name="Test" r:id="rId1"/></sheets><extLst><ext uri="calc">\#(preference)</ext></extLst></workbook>"#)
            try zip.add("xl/_rels/workbook.xml.rels",
                #"<Relationships xmlns="\#(package)/relationships"><Relationship Id="rId1" Type="\#(office)/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="\#(office)/styles" Target="styles.xml"/></Relationships>"#)
            try zip.add("xl/styles.xml",
                #"<styleSheet xmlns="\#(main)"><numFmts><numFmt numFmtId="164" formatCode="\#(format)"/></numFmts><fonts><font><color theme="1"/></font></fonts><cellStyleXfs><xf numFmtId="164"/></cellStyleXfs><cellXfs><xf numFmtId="164"/></cellXfs></styleSheet>"#)
            try zip.add("xl/worksheets/sheet1.xml",
                #"<worksheet xmlns="\#(main)"><sheetData><row r="1"><c r="A1" s="0">\#(content)</c></row></sheetData></worksheet>"#)
            try zip.finish()
            return url
        }
        XCTAssertEqual(try SpreadsheetFiles.read([generate(pref)]).tables.first?.rows, [["123"]])
        XCTAssertEqual(try SpreadsheetFiles.read([generate("")]).tables.first?.rows, [["123"]])
        for bad in [";;;", "General;;;", "[White]General", "yyyy-mm-dd"] {
            XCTAssertThrowsError(try SpreadsheetFiles.read([generate(pref, bad)]))
        }
        XCTAssertThrowsError(try SpreadsheetFiles.read([generate(pref, "General", "<f>1+1</f><v>2</v>")]))
        for unrelated in [pref.replacingOccurrences(of: "ExcelA1", with: "Unknown"),
                          pref.replacingOccurrences(of: "libreoffice.org", with: "example.invalid"),
                          pref.replacingOccurrences(of: "/>", with: "><sheets/></x:extCalcPr>")] {
            XCTAssertThrowsError(try SpreadsheetFiles.read([generate(unrelated)]))
        }
    }

    func testCancelledReaderDoesNotMutateInput() async throws {
        let original = Data("x,y\nA,01234".utf8)
        let url = try file("file.csv", original)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SpreadsheetFiles.read([url])
        }
        do { _ = try await task.value; XCTFail("ignored cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: url), original)
    }
}
