import Foundation
#if !WORD_ALIGNMENT_PRINT
#if canImport(FoundationXML)
import FoundationXML
#endif
import XCTest
@testable import ToolboxCore
#endif

// The print check compiles these same synthetic pages with the production writer.
private enum AlignmentPages {
    static let a4 = CGSize(width: 595, height: 842)
    static let band = CGRect(x: 32, y: 800, width: 530, height: 29)
    // Navy with an orange corner, plus an independent red body logo.
    static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAGoAAAAGCAIAAACkdZzhAAAAMElEQVR4nGP8P5MBAhhnpTGMAhIB00A7YGiD0eCjCDAyGI/mWfLBaOqjCIwGH0UAAMp6Az1X044lAAAAAElFTkSuQmCC")!
    static let logo = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAYAAAAGCAIAAABvrngfAAAAFElEQVR4nGO8ayHKgAqYGDAANYUAhkYBNiyrQAsAAAAASUVORK5CYII=")!

    static func line(_ text: String, _ x: CGFloat, _ baseline: CGFloat, _ width: CGFloat,
                     _ size: CGFloat = 12, color: UInt32 = 0) -> WordLine {
        let rect = CGRect(x: x, y: baseline - 1.075 * size, width: width, height: 1.374 * size)
        return WordLine(text: text, rect: rect, fontSize: size, bold: false, color: color)
    }

    static var ledger: WordPage {
        WordPage(points: a4, lines: [
            line("Invoice", 277, 90, 41),
            line("Item", 40, 112, 23), line("Qty", 350, 112, 18.7), line("Amount", 418.6, 112, 41.4),
            line("Shipping", 40, 134, 47), line("12,345,678.90", 383.3, 134, 76.7),
            line("Sale", 40, 156, 24), line("50", 350, 156, 13.3), line("2,456.00", 413.3, 156, 46.7),
            line("Freight", 40, 178, 38), line("1", 356.6, 178, 6.7),
            line("TOTAL", 40, 827, 33, 10), line("12", 429.9, 827, 11.1, 10),
            line("34.56", 448.9, 827, 25, 10)
        ], graphics: [], shapes: [
            WordShape(rect: CGRect(x: 374, y: 98, width: 0.6, height: 88), fill: 0x777777, stroke: nil, lineWidth: 0),
            WordShape(rect: CGRect(x: 445, y: 806, width: 0.7, height: 31), fill: 0x777777, stroke: nil, lineWidth: 0)
        ])
    }

    static func summary(picture: Bool) -> WordPage {
        let lines = [
            line(picture ? "Bitmap" : "Vector", 100, 90, 44),
            line("Total", 55, 819, 23, 10, color: 0xffffff),
            line("69.12", picture ? 485 : 470, 819, picture ? 25 : 40, picture ? 10 : 16, color: 0xffffff)
        ]
        let images = [WordGraphic(png: logo, rect: CGRect(x: 40, y: 70, width: 30, height: 30)),
                      WordGraphic(png: png, rect: band)]
        let shape = WordShape(rect: band, fill: 0x003366, stroke: nil, lineWidth: 0)
        return WordPage(points: a4, lines: lines, graphics: picture ? images : [], shapes: picture ? [] : [shape])
    }

    static func write(to url: URL) throws {
        try WordDocument.write(to: url) { writer in
            try writer.append(mixed: ledger)
            try writer.append(mixed: summary(picture: true))
            try writer.append(mixed: WordPage(points: a4, lines: [line("Plain", 40, 90, 30)], graphics: []))
            try writer.append(mixed: summary(picture: false))
        }
    }
}

#if WORD_ALIGNMENT_PRINT
@main
enum AlignmentExport {
    static func main() throws {
        try AlignmentPages.write(to: URL(fileURLWithPath: "alignment.docx"))
    }
}
#else
final class WordAlignmentTests: XCTestCase {
    func testNarrowAmountsKeepAllDigitsAfterFontSubstitution() throws {
        let cases: [(String, CGFloat, CGFloat, CGFloat)] = [
            ("21.75", 18, 49.5, 51.54), ("-43.62", 18, 55.35, 58.04),
            ("1,234.56", 18, 80.15, 80.16), ("12,345,678.90", 12, 84, 87.80)
        ]
        for (value, size, available, printed) in cases {
            let run = AlignmentPages.line(value, 0, 50, available, size)
            let cell = WordLayout.Cell(runs: [run], left: 0, right: Int(available * 20))
            let percent = try cell.widthPercent(available: cell.right, height: 480, scale: 1)
            XCTAssertLessThan(printed * CGFloat(percent) / 100, available - 1, value)
            XCTAssertGreaterThanOrEqual(percent, 80, value)
            XCTAssertEqual(try cell.widthPercent(available: 2800, height: 480, scale: 1), 100, value)
        }
    }

    private func document() throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: url) }
        try AlignmentPages.write(to: url)
        return try Data(contentsOf: url)
    }

    private func xml(_ bytes: Data, _ part: String) throws -> String {
        let data = try OfficeText.archiveMember(bytes, name: "word/" + part)
        let parser = XMLParser(data: data)
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? part)
        return String(decoding: data, as: UTF8.self)
    }

    func testQuantityAndAmountKeepDistinctTabsWithoutSplittingDecimalFragments() throws {
        let rows = try WordLayout(AlignmentPages.ledger).footerRows
        XCTAssertEqual(rows.map { $0.map(\.text) }, [["TOTAL", "12", "34.56"]])
        let footer = try xml(document(), "footer1.xml")
        XCTAssertEqual(footer.components(separatedBy: "<w:tab/>").count - 1, 2)
        XCTAssertFalse(footer.contains("1234.56"))
        let lines = [AlignmentPages.line("12", 430, 825, 11, 10),
                     AlignmentPages.line("17.", 448, 825, 18, 15),
                     AlignmentPages.line("25", 467, 825, 16, 15)]
        let page = WordPage(points: AlignmentPages.a4, lines: lines, graphics: [])
        XCTAssertEqual(try WordLayout(page).footerRows.map { $0.map(\.text) }, [["12", "17.25"]])
        XCTAssertEqual(WordAmount.merge(lines).map(\.text), ["12", "17.25"])
    }

    func testNarrowDividerBlocksJoiningOnBothBodyAndFooterRows() throws {
        let rule = CGRect(x: 442, y: 710, width: 1, height: 125)
        let lines = [CGFloat(730), 824].flatMap { y in
            [AlignmentPages.line("12", 430, y, 11), AlignmentPages.line("34.56", 444, y, 30)]
        }
        let page = WordPage(points: AlignmentPages.a4, lines: lines, graphics: [
            WordGraphic(png: AlignmentPages.png, rect: rule)
        ])
        let layout = try WordLayout(page)
        XCTAssertEqual(layout.rows.first?.cells.count, 2)
        XCTAssertEqual(layout.footerRows.first?.map(\.text), ["12", "34.56"])
    }

    func testWideGapConstrainsBothSeparatorsInEitherRowOrder() throws {
        let ledger = AlignmentPages.ledger
        for sparseFirst in [false, true] {
            var lines = Array(ledger.lines[1...5])
            if sparseFirst {
                lines = lines.map { line in
                    let rect = line.rect.offsetBy(dx: 0, dy: line.text == "Shipping" || line.looksLikeAmount ? -22 : 22)
                    return WordLine(text: line.text, rect: rect, fontSize: line.fontSize, bold: false, color: 0)
                }
            }
            let layout = try WordLayout(WordPage(points: ledger.points, lines: lines, graphics: []))
            let table = layout.table(at: 0)
            XCTAssertEqual(table.end, 2)
            XCTAssertEqual(table.edges.count, 4)
            let split = try XCTUnwrap(table.edges.dropLast().last)
            XCTAssertGreaterThan(split, 368 * 20)
            XCTAssertLessThan(split, 383 * 20)
        }
    }

    func testBlankQuantityAndAmountAreWritableWithoutUnmergingTheTitle() throws {
        let body = try xml(document(), "document.xml")
        XCTAssertEqual(body.components(separatedBy: "<w:gridSpan ").count - 1, 1)
        XCTAssertTrue(body.contains(#"<w:gridSpan w:val="3"/>"#))
        let rows = body.components(separatedBy: "<w:tr>").dropFirst()
        for (name, column, indent) in [("Shipping", 1, 254), ("Freight", 2, 2700)] {
            let row = try XCTUnwrap(rows.first { $0.contains(name) })
            let cells = row.components(separatedBy: "<w:tc>").dropFirst()
            XCTAssertEqual(cells.count, 3)
            let cell = try XCTUnwrap(cells.dropFirst(column).first?.components(separatedBy: "</w:tc>").first)
            XCTAssertFalse(cell.contains("<w:t "))
            XCTAssertTrue(cell.contains(#"w:line="293" w:lineRule="exact""#))
            XCTAssertTrue(cell.contains(#"<w:sz w:val="24"/>"#))
            XCTAssertTrue(cell.contains("<w:ind w:right=\"\(indent)\"/><w:jc w:val=\"right\"/>"))
        }
    }

    func testLongValuesKeepLeadingAndTrailingBlanksUnderSpanningHeaders() throws {
        let page = WordPage(points: AlignmentPages.a4, lines: [
            AlignmentPages.line("Left group", 40, 90, 176), AlignmentPages.line("Right group", 260, 90, 185),
            AlignmentPages.line("Description", 40, 112, 65), AlignmentPages.line("Price", 188, 112, 27),
            AlignmentPages.line("Count", 305, 112, 35), AlignmentPages.line("Amount", 405, 112, 41),
            AlignmentPages.line("12,345,678.90", 138.3, 134, 76.7), AlignmentPages.line("123456789012", 300, 134, 80)
        ], graphics: [])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: url) }
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let body = try xml(Data(contentsOf: url), "document.xml")
        let rows = body.components(separatedBy: "<w:tr>").dropFirst()
        XCTAssertEqual(rows.count, 3)
        let heading = try XCTUnwrap(rows.first)
        XCTAssertEqual(heading.components(separatedBy: #"<w:gridSpan w:val="2"/>"#).count - 1, 2)
        let values = try XCTUnwrap(rows.last)
        XCTAssertFalse(values.contains("<w:gridSpan"))
        let cells = values.components(separatedBy: "<w:tc>").dropFirst().map { $0.components(separatedBy: "</w:tc>")[0] }
        XCTAssertEqual(cells.count, 4)
        XCTAssertEqual(cells.map { $0.contains("<w:t ") }, [false, true, true, false])
    }

    func testPNGUsesItsOwnFooterRelationshipAndDoesNotLeakIntoTheNextSection() throws {
        let data = try document()
        let body = try xml(data, "document.xml")
        let links = try xml(data, "_rels/document.xml.rels")
        let footer = try xml(data, "footer2.xml")
        let local = try xml(data, "_rels/footer2.xml.rels")
        XCTAssertTrue(body.contains(#"r:embed="rId1""#))
        XCTAssertFalse(body.contains(#"r:embed="rId2""#))
        XCTAssertFalse(links.contains("media/image2.png"))
        XCTAssertTrue(footer.contains(#"r:embed="rId2""#))
        XCTAssertTrue(footer.contains(#"behindDoc="1""#))
        XCTAssertTrue(footer.contains(">69.12</w:t>"))
        XCTAssertTrue(local.contains(#"Id="rId2""#))
        XCTAssertTrue(local.contains("media/image2.png"))
        XCTAssertEqual(try OfficeText.archiveMember(data, name: "word/media/image2.png"), AlignmentPages.png)
        let next = try xml(data, "footer3.xml")
        XCTAssertFalse(next.contains("w:drawing"))
        XCTAssertFalse(next.contains("69.12"))
    }

    func testDifferentSizesStayTogetherAcrossTheFooterBoundary() throws {
        let page = AlignmentPages.summary(picture: false)
        let layout = try WordLayout(page)
        XCTAssertEqual(layout.rows.count, 1)
        XCTAssertEqual(layout.footerRows.map { $0.map(\.text) }, [["Total", "69.12"]])
        let data = try document()
        let footer = try xml(data, "footer4.xml")
        XCTAssertTrue(footer.contains(#"<w:sz w:val="32"/>"#))
        XCTAssertTrue(footer.contains(">69.12</w:t>"))
        XCTAssertFalse(try xml(data, "document.xml").contains("69.12"))
    }

    func testMixedSizeBodyRowPreservesAmountAndBaseline() throws {
        let amount = AlignmentPages.line("69.12", 460, 300, 60, 24)
        let page = WordPage(points: AlignmentPages.a4, lines: [
            AlignmentPages.line("Grand", 40, 300, 25, 8),
            AlignmentPages.line("Total", 80, 300, 20, 8), amount
        ], graphics: [])
        let layout = try WordLayout(page)
        XCTAssertEqual(layout.rows.count, 1)
        let row = try XCTUnwrap(layout.rows.first)
        XCTAssertEqual(row.cells.count, 3)
        XCTAssertEqual(row.top + row.height / 2, Int((amount.rect.midY * 20).rounded()))
        XCTAssertGreaterThanOrEqual(row.height, 24 * 20)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: url) }
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let proof = try WordProof(Data(contentsOf: url))
        let lines = try XCTUnwrap(proof.pages.first).lines
        XCTAssertEqual(lines.flatMap(\.runs).map(\.text), ["Grand", "Total", "69.12"])
        XCTAssertEqual(lines.flatMap(\.runs).map(\.size), [8, 8, 24])
        XCTAssertEqual(Set(lines.map(\.y)).count, 1)
    }

    func testMixedSizeBodyFallbackRejectsStackedLabelsDifferentBaselinesAndShortDots() throws {
        let amount = AlignmentPages.line("69.12", 460, 300, 60, 24)
        let label = AlignmentPages.line("Total", 40, 300, 25, 8)
        let dot = WordLine(text: ".", rect: CGRect(x: 100, y: 300, width: 2, height: 2),
                           fontSize: 8, bold: false, color: 0)
        for others in [[AlignmentPages.line("Same", 460, 300, 25, 8)],
                       [AlignmentPages.line("Top", 40, 296, 25, 8), label],
                       [AlignmentPages.line("Below", 40, 303, 25, 8)], [dot]] {
            let page = WordPage(points: AlignmentPages.a4, lines: others + [amount], graphics: [])
            let layout = try WordLayout(page)
            XCTAssertEqual(layout.rows.count, 2, others.map(\.text).joined())
            XCTAssertEqual(layout.rows.flatMap(\.cells).flatMap(\.runs).count, others.count + 1)
        }
    }

    func testLargeNumberUsesItsBaselineEvenWhenTwoSmallerLabelsShareTheFooter() throws {
        let page = WordPage(points: AlignmentPages.a4, lines: [
            AlignmentPages.line("Grand", 40, 819, 25, 8), AlignmentPages.line("Total", 80, 819, 20, 8),
            AlignmentPages.line("69.12", 460, 819, 60, 24)
        ], graphics: [])
        let layout = try WordLayout(page)
        XCTAssertTrue(layout.rows.isEmpty)
        XCTAssertEqual(layout.footerRows.map { $0.map(\.text) }, [["Grand", "Total", "69.12"]])
        let line = try XCTUnwrap(layout.footerPlacements.first)
        XCTAssertEqual(layout.height - layout.footerDistance - line.height / 2, Int((page.lines[2].rect.midY * 20).rounded()))
    }
}
#endif
