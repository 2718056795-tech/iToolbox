import Foundation
import XCTest

@testable import ToolboxCore

final class WordDocumentTests: XCTestCase {
    private var folder: URL!
    private var url: URL { folder.appendingPathComponent("文档.docx") }
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }
    func testBodyRoundTripAndPageBreaks() throws {
        try WordDocument.write(to: url) { doc in
            try doc.append(text: " 原件 00123\t<&>\r\n第二行\u{0}")
            try doc.append(text: "")
            try doc.append(text: "請求書 / ABC-123")
        }
        let data = try Data(contentsOf: url)
        let xml = String(decoding: try OfficeText.archiveMember(data, name: "word/document.xml"), as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "<w:pageBreakBefore/>").count, 3)
        XCTAssertTrue(xml.contains("&lt;&amp;&gt;"))
        XCTAssertTrue(xml.contains("<w:tab/>"))
        XCTAssertFalse(xml.contains("\u{0}"))
        var writer = DocumentMarkdown.Writer()
        try OfficeText.convert(data, into: &writer)
        XCTAssertTrue(xml.contains("請求書"))
        XCTAssertThrowsError(try WordDocument.write(to: url) { try $0.append(text: "overwrite") })
        XCTAssertEqual(try Data(contentsOf: url), data)
    }
    func testFailureAndCancellationLeaveNoFiles() throws {
        XCTAssertThrowsError(try WordDocument.write(to: url) { try $0.append(text: "\r\n ") })
        XCTAssertThrowsError(try WordDocument.write(to: url) { try $0.append(jpeg: Data(), points: .zero) })
        XCTAssertThrowsError(
            try WordDocument.write(to: url) { writer in
                try writer.append(text: "一")
                throw CancellationError()
            }
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
    func testLargeBodyAndPageLimit() throws {
        XCTAssertThrowsError(
            try WordDocument.write(to: url) { try $0.append(text: String(repeating: "\n", count: 70000)) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
