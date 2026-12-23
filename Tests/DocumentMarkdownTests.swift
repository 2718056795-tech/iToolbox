import Foundation
import XCTest
#if canImport(PDFKit)
import CoreGraphics
import CoreText
#endif
@testable import ToolboxCore

final class DocumentMarkdownTests: XCTestCase {
    private func convert(_ data: Data, _ ext: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try DocumentMarkdown.convert(url, title: "示例")
    }

    func testCSVQuotedCellsAndLineBreaks() throws {
        let csv = "\u{feff}编号,备注,日期\r\n001,\"甲,乙\"\"丙\"\"\r\n丁|戊\",\r\n002,\\<表>\r\n"
        let output = try convert(Data(csv.utf8), "CSV")
        XCTAssertEqual(output, """
        # 示例

        | 编号 | 备注 | 日期 |
        | --- | --- | --- |
        | 001 | 甲,乙"丙"<br>丁\\|戊 |  |
        | 002 | \\\\&lt;表&gt; |  |

        """)
    }

    func testTSVAndRaggedRows() throws {
        let input = "表头\r\n\"A\tB\"\t\"C\"\r\n\r\n\t"
        let result = try convert(Data(input.utf8), "tsv")
        XCTAssertTrue(result.contains("| 表头 |  |\n| --- | --- |\n| A\tB | C |\n|  |  |\n"))
    }

    func testBadQuotesAndOversizedTableFail() {
        for source in ["a,\"b", "a,b\"c", "a,\"b\"c", String(repeating: ",", count: 256)] {
            XCTAssertThrowsError(try convert(Data(source.utf8), "csv"))
        }
    }

    func testPlainTextAndExistingMarkdown() throws {
        let input = "中文\r\n![图片](示例) <b> &"
        let utf16 = Data([0xff, 0xfe]) + (try XCTUnwrap(input.data(using: .utf16LittleEndian)))
        XCTAssertEqual(try convert(utf16, "txt"), "# 示例\n\n中文\n!\\[图片\\](示例) &lt;b&gt; &amp;")
        let markdown = "---\n标签: 示例\n---\n# 标题\n\n**样本**\n"
        XCTAssertEqual(try convert(Data(markdown.utf8), "md"), markdown)
        XCTAssertThrowsError(try convert(Data([0xfe, 0x10, 0xff]), "txt"))
        XCTAssertThrowsError(try convert(Data(" \n".utf8), "txt"))
        XCTAssertThrowsError(try convert(Data("旧格式".utf8), "doc"))
        XCTAssertThrowsError(try DocumentMarkdown.convert(URL(string: "https://example.invalid/sample.txt")!, title: ""))
    }

    func testJSONKeepsLiteralNumbersAndRejectsInvalidInput() throws {
        let json = #"{"b":12345678901234567890, "a":"测试"}"#
        let output = try convert(Data(json.utf8), "json")
        XCTAssertTrue(output.hasSuffix("```json\n\(json)\n```\n"))
        XCTAssertThrowsError(try convert(Data("{".utf8), "json"))
    }

    func testOutputCapAccountsForMarkup() {
        XCTAssertThrowsError(try convert(Data(repeating: 38, count: 430_000), "txt")) {
            XCTAssertTrue($0.localizedDescription.contains("2 MB"))
        }
    }

    func testCancellation() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try DocumentMarkdown.convert(URL(fileURLWithPath: "/unused.txt"), title: "")
        }
        do {
            _ = try await task.value
            XCTFail("取消后不应继续读取")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    #if canImport(PDFKit)
    func testPDFPageNumbersAndScanWarning() throws {
        var rect = CGRect(x: 0, y: 0, width: 220, height: 300)
        for withText in [true, false] {
            let data = NSMutableData()
            let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
            let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &rect, nil))
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 20, y: 20, width: 20, height: 20))
            context.endPDFPage()
            if withText {
                context.beginPDFPage(nil)
                let font = CTFontCreateWithName("Helvetica" as CFString, 15, nil)
                let string = NSAttributedString(string: "SAMPLE", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                context.textPosition = CGPoint(x: 15, y: 140)
                CTLineDraw(CTLineCreateWithAttributedString(string as CFAttributedString), context)
                context.endPDFPage()
            }
            context.closePDF()
            if withText {
                let result = try convert(data as Data, "pdf")
                XCTAssertTrue(result.contains("## 第 1 页\n\n（此页没有可提取的文字层。）"))
                XCTAssertTrue(result.contains("## 第 2 页\n\nSAMPLE"))
            } else {
                XCTAssertThrowsError(try convert(data as Data, "pdf")) {
                    XCTAssertTrue($0.localizedDescription.contains("文字识别"))
                }
            }
        }
    }
    #endif
}
