import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import XCTest
@testable import ToolboxCore

final class WordSectionTests: XCTestCase {
    private func destination() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 60) -> WordLine {
        WordLine(text: text, rect: CGRect(x: x, y: y, width: width, height: 14),
                 fontSize: 11, bold: false, color: 0)
    }

    private func xml(_ data: Data, _ name: String = "word/document.xml") throws -> String {
        let part = try OfficeText.archiveMember(data, name: name)
        let parser = XMLParser(data: part)
        XCTAssertTrue(parser.parse(), name)
        return String(decoding: part, as: UTF8.self)
    }

    func testTightWrappedLinesUsePerLineSpacing() throws {
        let url = destination()
        let copy = ["First line", "第二行", "Third line"].enumerated().map { index, text in
            WordLine(text: text, rect: CGRect(x: 24, y: 730 + CGFloat(index) * 9.5, width: 150, height: 12),
                     fontSize: 7.2, bold: false, color: 0)
        }
        let page = WordPage(points: CGSize(width: 595, height: 842), lines: copy, graphics: [])
        let block = try XCTUnwrap(WordLayout(page).rows.first)
        XCTAssertEqual(block.cells.first?.visualLines.count, 3)
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let body = try xml(Data(contentsOf: url))
        XCTAssertEqual(body.components(separatedBy: "<w:br/>").count, 3)
        XCTAssertTrue(body.contains("w:line=\"\(block.height / 3)\""))
        XCTAssertFalse(body.contains("w:line=\"\(block.height)\""))
    }

    func testSectionFootersDoNotLeakIntoEmptyPagesOrOtherFooters() throws {
        let url = destination()
        let footers = ["", "FOOT-1", "FOOT-2", "", "FOOT-1"]
        try WordDocument.write(to: url) { writer in
            for (index, footer) in footers.enumerated() {
                let size = index == 2 ? CGSize(width: 842, height: 595) : CGSize(width: 595, height: 842)
                var lines = [line("BODY-\(index)", 60, 120), line("LAST-\(index)", 60, size.height - 37)]
                if !footer.isEmpty { lines.append(line(footer, 60, size.height - 26)) }
                try writer.append(mixed: WordPage(points: size, lines: lines, graphics: []))
            }
        }
        let data = try Data(contentsOf: url)
        let doc = try xml(data)
        let links = try xml(data, "word/_rels/document.xml.rels")
        let types = try xml(data, "[Content_Types].xml")
        let sections = doc.components(separatedBy: "</w:sectPr>").dropLast()
        XCTAssertEqual(sections.count, footers.count)
        XCTAssertFalse(doc.contains("FOOT-"))
        XCTAssertFalse(doc.contains("<w:titlePg"))
        for (index, page) in sections.enumerated() {
            let section = try XCTUnwrap(page.components(separatedBy: "<w:sectPr>").last)
            XCTAssertTrue(page.contains("BODY-\(index)"))
            XCTAssertTrue(section.contains("w:bottom=\"\(footers[index].isEmpty ? 0 : 560)\""))
            if index == 0 {
                XCTAssertFalse(section.contains("footerReference"))
                continue
            }
            let id = index == 1 ? "rIdFooter" : "rIdFooter\(index)"
            let file = "footer\(index).xml"
            XCTAssertTrue(section.hasPrefix("<w:footerReference w:type=\"default\" r:id=\"\(id)\"/><w:type "))
            XCTAssertTrue(links.contains("Id=\"\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer\" Target=\"\(file)\""))
            XCTAssertTrue(types.contains("PartName=\"/word/\(file)\""))
            let part = try xml(data, "word/" + file)
            XCTAssertTrue(part.contains("<w:p"))
            for value in ["FOOT-1", "FOOT-2"] {
                XCTAssertEqual(part.contains(value), value == footers[index])
            }
        }
    }

    func testMultipleFooterRowsReserveSpaceForTheSectionBreakAndEscapeText() throws {
        let url = destination()
        let page = WordPage(points: CGSize(width: 595, height: 842), lines: [
            line("NOTE", 60, 805), line("A & B", 460, 806),
            line("A & B", 60, 806), line("<end>\u{0}", 60, 823)
        ], graphics: [])
        let layout = try WordLayout(page)
        XCTAssertEqual(layout.rows.count, 1)
        XCTAssertEqual(layout.footerRows.count, 2)
        let last = try XCTUnwrap(layout.rows.last)
        XCTAssertLessThan(last.top + last.height + 20, layout.height - layout.bottomMargin)
        try WordDocument.write(to: url) { writer in
            try writer.append(mixed: page)
            try writer.append(mixed: WordPage(points: page.points, lines: [], graphics: []))
        }
        let data = try Data(contentsOf: url)
        let footer = try xml(data, "word/footer1.xml")
        XCTAssertEqual(footer.components(separatedBy: "A &amp; B").count - 1, 2)
        XCTAssertTrue(footer.contains("&lt;end&gt;"))
        XCTAssertTrue(footer.contains(#"<w:tab w:val="left" w:pos="9200"/>"#))
        XCTAssertFalse(try xml(data, "word/footer2.xml").contains("<w:t "))
        XCTAssertEqual(try xml(data).components(separatedBy: "<w:sectPr>").count - 1, 2)
    }

    func testReviewedTableWidthsIncludeRoundingAndMergedCells() throws {
        let url = destination()
        let table = ExtractedTable(page: 1, number: 1, estimated: false,
                                   rows: [["Heading", "", "", "D", "E", "F", "G"]],
                                   merged: [.init(rows: 0...0, columns: 0...2, text: "Heading")])
        try WordDocument.writeTables([table], to: url)
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains(#"<w:tblW w:w="9360" w:type="dxa"/>"#))
        XCTAssertTrue(doc.contains(#"<w:tblLayout w:type="fixed"/>"#))
        let edges = (0...7).map { $0 * 9360 / 7 }
        let grid = (0..<7).map { "<w:gridCol w:w=\"\(edges[$0 + 1] - edges[$0])\"/>" }.joined()
        XCTAssertTrue(doc.contains("<w:tblGrid>" + grid + "</w:tblGrid>"))
        let widths = doc.components(separatedBy: #"<w:tcW w:w=""#).dropFirst().compactMap {
            Int($0.prefix(while: \.isNumber))
        }
        let unmerged: [Int] = (3..<7).map { edges[$0 + 1] - edges[$0] }
        XCTAssertEqual(widths, [edges[3]] + unmerged)
    }

    func testShortLabelAfterLogoPreservesItsHorizontalOffset() throws {
        let url = destination()
        let page = WordPage(points: CGSize(width: 595, height: 842), lines: [
            line("OFFSET", 140, 48, 78), line("CENTERED", 258, 140, 79),
            line("RIGHTSIDE", 365, 240, 84)
        ], graphics: [])
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let paragraphs = try xml(Data(contentsOf: url)).components(separatedBy: "<w:p>")
        for (name, indent) in [("OFFSET", 2800), ("RIGHTSIDE", 7300)] {
            let p = try XCTUnwrap(paragraphs.first { $0.contains(name) })
            XCTAssertTrue(p.contains("<w:ind w:left=\"\(indent)\"/>"))
            XCTAssertTrue(p.contains(#"<w:jc w:val="left"/>"#))
        }
        let centered = try XCTUnwrap(paragraphs.first { $0.contains("CENTERED") })
        XCTAssertTrue(centered.contains(#"<w:jc w:val="center"/>"#))
    }

    func testOnlyAdjacentHeadingSpansTableAndWideCenteredTitleStaysCentered() throws {
        let url = destination()
        try WordDocument.write(to: url) { writer in
            for top: CGFloat in [20, 120] {
                try writer.append(mixed: WordPage(points: CGSize(width: 360, height: 500), lines: [
                    line("Heading", 30, top, 300), line("Item", 20, 150), line("Amount", 270, 150)
                ], graphics: []))
            }
        }
        let doc = try xml(Data(contentsOf: url))
        let tables = doc.components(separatedBy: "<w:tbl>")
        XCTAssertEqual(tables.count, 3)
        XCTAssertTrue(tables.first?.contains("Heading") == true)
        let title = try XCTUnwrap(tables.last?.components(separatedBy: "</w:tr>").first)
        XCTAssertTrue(title.contains("Heading"))
        XCTAssertTrue(title.contains(#"<w:jc w:val="center"/>"#))
        XCTAssertEqual(doc.components(separatedBy: "<w:gridSpan ").count - 1, 1)
    }

    func testMixedTableTitleHeaderAndSparseRowUseTheSameGrid() throws {
        let url = destination()
        let page = WordPage(points: CGSize(width: 360, height: 500), lines: [
            line("Page heading", 135, 18, 90), line("Title", 160, 120, 40),
            line("Item", 20, 150, 40), line("Qty", 150, 150, 30), line("Amount", 280, 150, 40),
            line("A", 20, 174, 40), line("17.25", 280, 174, 40)
        ], graphics: [])
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains(#"<w:tblW w:w="7200" w:type="dxa"/>"#))
        XCTAssertTrue(doc.contains(#"<w:gridCol w:w="2100"/><w:gridCol w:w="2500"/><w:gridCol w:w="2600"/>"#))
        XCTAssertTrue(doc.contains(#"<w:tcW w:w="7200" w:type="dxa"/><w:gridSpan w:val="3"/>"#))
        for width in [2100, 2500, 2600] {
            XCTAssertEqual(doc.components(separatedBy: "<w:tcW w:w=\"\(width)\" w:type=\"dxa\"/>").count - 1, 2)
        }
        let titleRow = try XCTUnwrap(doc.components(separatedBy: "<w:tr>").dropFirst().first)
        XCTAssertTrue(titleRow.contains("Title"))
        XCTAssertTrue(titleRow.contains(#"<w:jc w:val="center"/>"#))
        XCTAssertFalse(doc.contains("w:ind w:center"))
        XCTAssertEqual(doc.components(separatedBy: #"<w:ind w:right="800"/><w:jc w:val="right"/>"#).count - 1, 2)
    }
}
