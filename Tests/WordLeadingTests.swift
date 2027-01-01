import Foundation
import XCTest
@testable import ToolboxCore

final class WordLeadingTests: XCTestCase {
    private let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAwAAAAMCAIAAADZF8uwAAAAF0lEQVR4nGMU8VzBQAgwEVQxqmgAFAEA2KkBHQF5VL0AAAAASUVORK5CYII=")!

    private func page(_ tops: [CGFloat], image: CGRect? = nil, shapes: [WordShape] = []) -> WordPage {
        let lines = tops.map {
            WordLine(text: "Service information", rect: CGRect(x: 48, y: $0, width: 104, height: 14),
                     fontSize: 12, bold: false, color: 0)
        }
        let graphics = image.map { [WordGraphic(png: png, rect: $0)] } ?? []
        return WordPage(points: CGSize(width: 600, height: 800), lines: lines, graphics: graphics, shapes: shapes)
    }

    private func counts(_ page: WordPage) throws -> [Int] {
        try WordLayout(page).rows.map { $0.cells[0].visualLines.count }
    }

    func testDifferentPitchesStaySeparateEvenWithoutArtwork() throws {
        let first = (0..<10).map { CGFloat(87 + 18 * $0) }
        let second = (0..<10).map { CGFloat(277 + 28 * $0) }
        XCTAssertEqual(try counts(page(first + second)), [10, 10])
        XCTAssertEqual(try counts(page(second + (0..<10).map { CGFloat(547 + 18 * $0) })), [10, 10])
    }

    func testPageAnchorKeepsItsGapInTheWrittenParagraphs() throws {
        let first = (0..<10).map { CGFloat(87 + 18 * $0) }
        let second = (0..<10).map { CGFloat(277 + 28 * $0) }
        let image = CGRect(x: 48, y: 323, width: 100, height: 9)
        let source = page(first + second, image: image)
        XCTAssertEqual(try counts(source), [10, 2, 8])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: file) }
        try WordDocument.write(to: file) { try $0.append(mixed: source) }
        let bytes = try OfficeText.archiveMember(Data(contentsOf: file), name: "word/document.xml")
        let xml = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(xml.contains("<wp:positionV relativeFrom=\"page\"><wp:posOffset>\(323 * 12_700)</wp:posOffset>"))
        var cursor = 0
        var lines = 0
        for paragraph in xml.components(separatedBy: "</w:p>").dropLast() {
            let value = try XCTUnwrap(paragraph.components(separatedBy: "w:line=\"").dropFirst().first)
            let height = try XCTUnwrap(Int(value.prefix { $0.isNumber }))
            let count = paragraph.components(separatedBy: "<w:br/>").count
            let end = cursor + count * height
            if paragraph.contains("Service information") {
                XCTAssertTrue(end <= 323 * 20 || cursor >= 332 * 20)
                lines += count
            }
            cursor = end
        }
        XCTAssertEqual(lines, 20)
    }

    func testOnlyArtworkBetweenTheLinesInterruptsRegularLeading() throws {
        let tops: [CGFloat] = [80, 100.03, 120, 140.03]
        let rule = WordShape(rect: CGRect(x: 30, y: 117, width: 140, height: 1),
                             fill: 0x336699, stroke: nil, lineWidth: 0)
        XCTAssertEqual(try counts(page(tops, shapes: [rule])), [2, 2])
        XCTAssertEqual(try counts(page(tops, image: CGRect(x: 250, y: 116, width: 60, height: 3))), [4])
        XCTAssertEqual(try counts(page(tops, image: CGRect(x: 30, y: 60, width: 170, height: 100))), [4])
    }
}
