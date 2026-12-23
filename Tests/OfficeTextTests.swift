import Foundation
import XCTest
@testable import ToolboxCore

final class OfficeTextTests: XCTestCase {
    /// A single stored ZIP member assembled in memory; no files or Word installation needed.
    private func archive(_ content: String, prefix: String = "") -> Data {
        let part = Data("word/document.xml".utf8)
        let xml = Data("""
        \(prefix)<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:body>\(content)</w:body></w:document>
        """.utf8)
        var crc = UInt32.max
        for byte in xml {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xedb88320) }
        }
        var data = Data()
        func append(_ numbers: Int...) {
            for n in numbers { data.append(UInt8(n & 255)); data.append(UInt8(n >> 8)) }
        }
        func common() {
            append(20, 0, 0, 0, 0, Int(~crc & 65535), Int(~crc >> 16), xml.count, 0, xml.count, 0, part.count, 0)
        }
        append(0x4b50, 0x0403)
        common()
        data.append(part)
        data.append(xml)
        let directory = data.count
        append(0x4b50, 0x0201, 20)
        common()
        append(0, 0, 0, 0, 0, 0, 0)
        data.append(part)
        append(0x4b50, 0x0605, 0, 0, 1, 1, data.count - directory, 0, directory, 0, 0)
        return data
    }

    private func convert(_ data: Data) throws -> String {
        var writer = DocumentMarkdown.Writer()
        try OfficeText.convert(data, into: &writer)
        return writer.text
    }

    func testHeadingsRunsListsAndTable() throws {
        let input = archive("""
        <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>章</w:t></w:r><w:r><w:t>节</w:t></w:r></w:p>
        <w:p><w:pPr><w:numPr/></w:pPr><w:r><w:t>项目</w:t></w:r><w:del><w:r><w:t>废弃</w:t></w:r></w:del></w:p>
        <w:tbl>
          <w:tr><w:tc><w:p><w:r><w:t>甲</w:t></w:r></w:p></w:tc></w:tr>
          <w:tr><w:tc><w:p><w:r><w:t>乙|丙</w:t><w:br/><w:t>丁</w:t></w:r></w:p></w:tc></w:tr>
        </w:tbl>
        """)
        XCTAssertEqual(try convert(input), "## 章节\n\n- 项目\n\n| 甲 |\n| --- |\n| 乙\\|丙<br>丁 |\n\n")
    }

    func testRejectsDTDNoBodyAndBrokenXML() {
        let dtd = #"<!DOCTYPE document [<!ENTITY local "数据">]>"#
        XCTAssertThrowsError(try convert(archive("<w:p><w:t>&local;</w:t></w:p>", prefix: dtd)))
        XCTAssertThrowsError(try convert(archive("<w:p/>")))
        XCTAssertThrowsError(try convert(archive("<w:p><w:t>未闭合</w:t>")))
        XCTAssertThrowsError(try convert(Data()))
    }

    func testRejectsCorruptEncryptedAndOversizedEntries() {
        let original = archive("<w:p><w:t>正文</w:t></w:p>")
        let central = original.count - 22 - 46 - "word/document.xml".utf8.count
        for i in [0, 14, 18, 22, 30, 60, central + 8, central + 27, central + 45, original.count - 1] {
            var data = original
            data[i] ^= 1
            XCTAssertThrowsError(try convert(data))
        }
        XCTAssertThrowsError(try convert(original.dropLast(3)))
    }

    #if canImport(Compression)
    func testStandardDeflatedDocument() throws {
        // A synthetic document.xml member using ZIP method 8.
        let archive = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAIAANFl11uUznQdAAAAI0AAAARAAAAd29yZC9kb2N1bWVudC54bWyzKbdKyU8uzU3NK1GoyM3JK7Yqt1XKKCkpsNLXL07OSM1NLNbLL0jNA8ql5RflJpYAuUXp+uX5RSkFRfnJqcXFmXnpuTn6RgYGZvq5iZl5SnY25VZJ+SmVILoARJTYPVu7+Nm0dht9EBtEFoBJiCJ9hAPsAFBLAQIUAxQAAAAIAANFl11uUznQdAAAAI0AAAARAAAAAAAAAAAAAACAAQAAAAB3b3JkL2RvY3VtZW50LnhtbFBLBQYAAAAAAQABAD8AAACjAAAAAAA="))
        XCTAssertEqual(try convert(archive), "正文\n\n")
    }
    #endif
}
