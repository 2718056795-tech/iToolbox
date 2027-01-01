import XCTest
@testable import ToolboxCore

final class ToolSearchQueryTests: XCTestCase {
    func testFormatConversionsAndExtensions() {
        for key in ["ＰＤＦ → Ｗｏｒｄ", " PDF -> .Word ", "ＰＤＦ２ＷＯＲＤ", "pdf⇒word", "PDF转Word"] {
            XCTAssertEqual(ToolSearchQuery.key(key), "pdf转word", key)
        }
        XCTAssertEqual(ToolSearchQuery.key(" .ＤＯＣＸ "), "docx")
        XCTAssertEqual(ToolSearchQuery.key("图片 ➡️ .PDF"), "图片转pdf")
        XCTAssertEqual(ToolSearchQuery.key("PDF 2 JPG"), "pdf转jpg")
        XCTAssertEqual(ToolSearchQuery.key("Barcode → .XLSX"), "barcode转xlsx")
        XCTAssertEqual(ToolSearchQuery.key("QR Code 2 Excel"), "qrcode转excel")
        XCTAssertEqual(ToolSearchQuery.key(" \t\n "), "")
    }
    func testPreserveOtherNumbersAndPunctuation() {
        for query in ["code128", "bz2", "7-zip", "2-up", "3d", "wi-fi", "a.2b", "pdf2", "."] {
            XCTAssertEqual(ToolSearchQuery.key(query), query)
        }
        XCTAssertEqual(ToolSearchQuery.key("蓝牙 5.2"), "蓝牙5.2")
    }
}
