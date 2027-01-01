#if os(iOS) && canImport(iToolbox)
import XCTest
@testable import iToolbox

final class FavoriteToolsTests: XCTestCase {
    @MainActor
    func testOnePickerRowPerAvailableToolAndOnePerSharedAction() {
        let rows = Tool.favoriteGroups
        let tools = rows.flatMap(\.tools)
        XCTAssertEqual(Set(tools).count, tools.count)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        XCTAssertEqual(Set(tools), Set(Tool.allEntries + Tool.copyTools + Tool.pdfGroups.flatMap(\.tools)))
        XCTAssertTrue(tools.allSatisfy { $0.canPin })
        XCTAssertEqual(tools.filter { $0 == .readCodes || $0 == .table }.count, 2)
    }

    func testReorderingMigratesVisiblePinsButKeepsTemporarilyHiddenAndFutureKeys() {
        let old = "toPDF,unknown,word,pdfWord,pdfWord,notes,copyZip"
        let changed = Tool.updatedPins([.pdfWord, .pdf, .readCodes], replacing: old,
                                       available: [.pdf, .pdfWord, .notes, .readCodes])
        XCTAssertEqual(changed, "pdfWord,unknown,pdf,readCodes,copyZip")
        XCTAssertEqual(Tool.favorites(changed), [.pdfWord, .pdf, .readCodes, .copyZip])
        XCTAssertEqual(Tool.updatedPins([], replacing: changed, available: [.pdf, .pdfWord, .readCodes]),
                       "unknown,copyZip")
        XCTAssertEqual(Tool.updatedPins([.readCodes, .readCodes], replacing: "", available: [.readCodes]), "readCodes")
    }

    @MainActor
    func testBothTabsResolveAlternateKeyboardFormsAndKeepSpecificRoutes() {
        let examples: [(String, Tool)] = [("ＰＤＦ → ＷＯＲＤ", .pdfWord), (" .ＤＯＣＸ ", .pdfWord),
            ("PDF2JPG", .pdfImages), ("JPG -> .PDF", .imagesPDF), ("扫描条码", .readCodes),
            ("扫描二维码", .readCodes), ("Code 128", .readCodes), ("图片转表格", .table),
            ("PDF ⇒ XLSX", .table), ("7-Zip", .copyUnzip), (".pDf", .pdf)]
        for (key, expected) in examples {
            XCTAssertEqual(Tool.fileRows(matching: key).flatMap(\.tools), [expected], key)
            XCTAssertEqual(Tool.toolRows(matching: key).flatMap(\.tools), [expected], key)
        }
    }
}
#endif
