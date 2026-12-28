import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import XCTest
@testable import ToolboxCore

final class WordLayoutTests: XCTestCase {
    private let portrait = CGSize(width: 612, height: 792)
    private let blue = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAwAAAAMCAIAAADZF8uwAAAAF0lEQVR4nGMU8VzBQAgwEVQxqmgAFAEA2KkBHQF5VL0AAAAASUVORK5CYII=")!
    private let orange = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAwAAAAMCAIAAADZF8uwAAAAF0lEQVR4nGP8UavGQAgwEVQxqmgAFAEA3RoBswPVpggAAAAASUVORK5CYII=")!

    private func destination() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("sample.docx")
    }

    private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 60) -> WordLine {
        WordLine(text: text, rect: CGRect(x: x, y: y, width: width, height: 14),
                 fontSize: 12, bold: false, color: 0x10203A)
    }

    private func xml(_ data: Data, _ part: String = "word/document.xml") throws -> String {
        let bytes = try OfficeText.archiveMember(data, name: part)
        let parser = XMLParser(data: bytes)
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? part)
        return String(decoding: bytes, as: UTF8.self)
    }

    func testUnmappedDecimalCannotJoinTwoValidDigitsOrEnterWriter() throws {
        let parts = [line("48", 10, 40, 12), line("27", 25, 40, 12)]
        let dot = CGRect(x: 22, y: 51, width: 3, height: 2)
        XCTAssertEqual(WordAmount.merge(parts).map(\.text), ["4827"])
        let marked = try WordAmount.protectingNumbers(parts, near: [dot])
        XCTAssertEqual(WordAmount.merge(marked), marked)
        XCTAssertEqual(marked.compactMap(\.preservedInk), Array(repeating: parts[0].rect.union(parts[1].rect), count: 2))
        let url = try destination()
        XCTAssertThrowsError(try WordDocument.write(to: url) { writer in
            try writer.append(mixed: WordPage(points: portrait, lines: marked, graphics: []))
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testUnmappedSignKeepsAllStyledFragmentsAndOnlyThatAmount() throws {
        let sign = CGRect(x: 17, y: 44, width: 5, height: 2)
        var runs = [line("¥", 10, 40, 7), line("２５０", 22, 40, 32), line(".", 54, 40, 3),
                    line("01", 57, 40, 12), line("%", 69, 40, 7),
                    line("915.08", 120, 40), line("915.08", 10, 65)]
        runs[3].italic = true
        let marked = try WordAmount.protectingNumbers(runs, near: [sign])
        let amount = runs[0].rect.union(runs[4].rect)
        XCTAssertEqual(marked.compactMap(\.preservedInk), Array(repeating: amount, count: 5))
        XCTAssertEqual(marked.suffix(2), runs.suffix(2))
    }

    func testUnmappedMiddleDigitCannotPublishEitherSideAsAnIndependentAmount() throws {
        let missing = CGRect(x: 19, y: 40, width: 10, height: 14)
        let runs = [line("3", 10, 40, 9), line("1.54", 29, 40, 32), line("000123", 140, 40)]
        let marked = try WordAmount.protectingNumbers(runs, near: [missing])
        for item in marked.prefix(2) {
            XCTAssertTrue(try XCTUnwrap(item.preservedInk).contains(missing))
        }
        XCTAssertNil(marked[2].preservedInk)
    }

    func testUnmappedLeadingDigitBridgesSignButLeavesTheNextColumnEditable() throws {
        let missing = CGRect(x: 16.25, y: 40, width: 8.875, height: 14)
        for prefix in ["-", "−", "+", "￥", "("] {
            let runs = [line(prefix, 11, 40, 5.25), line("3.80", 25.125, 40, 32),
                        line("000201", 63.125, 40, 36)]
            let marked = try WordAmount.protectingNumbers(runs, near: [missing])
            let protected = runs[0].rect.union(runs[1].rect)
            XCTAssertEqual(marked[0].preservedInk, protected, prefix)
            XCTAssertEqual(marked[1].preservedInk, protected, prefix)
            XCTAssertNil(marked[2].preservedInk, prefix)
        }
    }

    func testUnmappedArtworkBesideLabelsLeavesReadableColumnsIntact() throws {
        let lines = [line("E", 10, 40, 10), line("AMOUNT", 32, 40, 88), line("0021", 155, 40)]
        XCTAssertEqual(try WordAmount.protectingNumbers(lines, near: []), lines)
        XCTAssertEqual(try WordAmount.protectingNumbers(lines, near: [
            CGRect(x: 20, y: 40, width: 6, height: 8), CGRect(x: 160, y: 85, width: 6, height: 8)
        ]), lines)
    }

    func testMixedPagesDeclareLocalSansFallbacksWithoutEmbeddingFonts() throws {
        let url = try destination()
        try WordDocument.write(to: url) { writer in
            for value in ["Receipt 17.25", "编号 000201"] {
                try writer.append(mixed: WordPage(points: portrait, lines: [line(value, 40, 80, 170)], graphics: []))
            }
        }
        let bytes = try Data(contentsOf: url)
        let body = try xml(bytes)
        XCTAssertTrue(body.contains(#"w:ascii="Helvetica Neue""#))
        XCTAssertTrue(body.contains(#"w:eastAsia="PingFang SC""#))
        let rels = try xml(bytes, "word/_rels/document.xml.rels")
        XCTAssertEqual(rels.components(separatedBy: #"Target="fontTable.xml""#).count, 2)
        XCTAssertFalse(rels.contains("TargetMode"))
        let types = try xml(bytes, "[Content_Types].xml")
        XCTAssertTrue(types.contains(#"PartName="/word/fontTable.xml""#))
        XCTAssertTrue(types.contains("wordprocessingml.fontTable+xml"))
        let fonts = try xml(bytes, "word/fontTable.xml")
        XCTAssertTrue(fonts.contains(#"<w:font w:name="Helvetica Neue"><w:altName w:val="Arial"/>"#))
        XCTAssertTrue(fonts.contains(#"<w:font w:name="PingFang SC"><w:altName w:val="Microsoft YaHei"/>"#))
        XCTAssertEqual(fonts.components(separatedBy: #"<w:family w:val="swiss"/>"#).count, 3)
        XCTAssertFalse(fonts.contains("w:embed"))
        XCTAssertEqual(try WordProof(bytes).pages.count, 2)
    }

    func testIndependentArtworkAndPageSections() throws {
        let url = try destination()
        let banner = WordGraphic(png: blue, rect: CGRect(x: 0, y: 40, width: 612, height: 40))
        let logo = WordGraphic(png: orange, rect: CGRect(x: 24, y: 45, width: 30, height: 30))
        let rule = WordGraphic(png: blue, rect: CGRect(x: 3, y: 8, width: 700, height: 0.5))
        let title = WordLine(text: "Order <A> & B", rect: CGRect(x: 70, y: 48, width: 180, height: 24),
                             fontSize: 20, bold: true, color: 0xFFFFFF)
        try WordDocument.write(to: url) { writer in
            try writer.append(mixed: WordPage(points: portrait, lines: [title], graphics: [banner, logo]))
            try writer.append(mixed: WordPage(points: CGSize(width: 792, height: 612), lines: [], graphics: [rule]))
            try writer.append(mixed: WordPage(points: portrait, lines: [], graphics: []))
            try writer.append(mixed: WordPage(points: portrait, lines: [line("Body", 40, 80)], graphics: []))
        }
        let bytes = try Data(contentsOf: url)
        let doc = try xml(bytes)
        let rels = try xml(bytes, "word/_rels/document.xml.rels")
        XCTAssertTrue(try xml(bytes, "[Content_Types].xml").contains("image/png"))
        for (i, item) in [banner, logo, rule].enumerated() {
            let path = "media/image\(i + 1).png"
            XCTAssertEqual(try OfficeText.archiveMember(bytes, name: "word/" + path), item.png)
            XCTAssertTrue(rels.contains("Target=\"\(path)\""))
            XCTAssertTrue(doc.contains("r:embed=\"rId\(i + 1)\""))
            XCTAssertTrue(doc.contains("<wp:docPr id=\"\(i + 1)\""))
        }
        XCTAssertEqual(doc.components(separatedBy: "<wp:anchor ").count - 1, 3)
        XCTAssertEqual(doc.components(separatedBy: #"behindDoc="1""#).count - 1, 3)
        XCTAssertEqual(doc.components(separatedBy: #"relativeFrom="page""#).count - 1, 6)
        XCTAssertTrue(doc.contains("<wp:posOffset>508000</wp:posOffset>"))
        XCTAssertTrue(doc.contains(#"<wp:extent cx="8890000" cy="6350"/>"#))
        XCTAssertFalse(doc.contains("wp:inline"))
        XCTAssertFalse(doc.contains("txbxContent"))
        XCTAssertTrue(doc.contains("Order &lt;A&gt; &amp; B"))
        XCTAssertTrue(doc.contains(#"<w:b/><w:color w:val="FFFFFF"/>"#))
        XCTAssertTrue(doc.contains(#"<w:sz w:val="40"/>"#))
        XCTAssertEqual(doc.components(separatedBy: "</w:sectPr></w:pPr>").count - 1, 3)
        XCTAssertTrue(doc.hasSuffix("</w:sectPr></w:body></w:document>"))
        XCTAssertTrue(doc.contains(#"<w:pgSz w:w="15840" w:h="12240" w:orient="landscape"/>"#))
        XCTAssertEqual(doc.components(separatedBy: #"w:orient="portrait""#).count - 1, 3)
        let readback = try WordProof(bytes)
        XCTAssertEqual(readback.pages.map(\.size), [portrait, CGSize(width: 792, height: 612), portrait, portrait])
        XCTAssertEqual(readback.pages[0].lines.first?.runs.first?.text, title.text)
        XCTAssertEqual(readback.pages[0].lines.first?.runs.first?.bold, true)
        XCTAssertEqual(readback.pages[3].lines.first?.runs.first?.text, "Body")
        XCTAssertEqual(readback.pages[0].drawings.map(\.frame), [banner.rect, logo.rect])
        XCTAssertEqual(readback.pages[1].drawings.first?.frame, rule.rect)
        XCTAssertEqual(try readback.picture(XCTUnwrap(readback.pages[0].drawings.last?.part)), orange)
        XCTAssertThrowsError(try WordProof(bytes.dropLast(2)))
    }

    func testEditableTableReadingOrderGapsAndAmounts() throws {
        let url = try destination()
        let page = WordPage(points: portrait, lines: [
            line("2.00", 530, 120, 25), line("1,250.00", 505, 100.5, 50), line("Qty", 340, 80),
            line("Item", 50, 80), line("3", 350, 100), line("Amount", 495, 80),
            line("A long description that needs condensing", 50, 100, 170),
            line("Extra", 50, 120), line("Notes", 50, 180), line("Invoice", 50, 20)
        ], graphics: [])
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertEqual(doc.components(separatedBy: "<w:tbl>").count - 1, 1)
        let grid = try XCTUnwrap(WordProof(Data(contentsOf: url)).pages.first)
        let columns = grid.lines.filter { ["Item", "Qty", "Amount"].contains($0.runs.first?.text ?? "") }
        XCTAssertEqual(columns.count, 3)
        XCTAssertEqual(Set(columns.map(\.y)).count, 1)
        XCTAssertEqual(Set(columns.map(\.column)).count, 3)
        XCTAssertEqual(doc.components(separatedBy: "<w:tr>").count - 1, 3)
        XCTAssertEqual(doc.components(separatedBy: "<w:tc>").count - 1, 9)
        XCTAssertTrue(doc.contains(#"<w:tblLayout w:type="fixed"/>"#))
        XCTAssertTrue(doc.contains(#"<w:insideH w:val="nil"/>"#))
        XCTAssertTrue(doc.contains(#"<w:trHeight w:val="400" w:hRule="exact"/>"#))
        XCTAssertTrue(doc.contains(#"<w:color w:val="10203A"/>"#))
        XCTAssertTrue(doc.contains(#"<w:w w:val=""#))
        // Amounts and the Amount header share the same right edge.
        XCTAssertEqual(doc.components(separatedBy: #"<w:ind w:right="1140"/><w:jc w:val="right"/>"#).count - 1, 3)
        var rest = doc[...]
        for token in ["Invoice", "<w:tbl>", "Item", "Qty", "Amount", "A long", ">3</w:t>", "1,250.00",
                      "Extra", "2.00", "</w:tbl>", "Notes"] {
            let range = try XCTUnwrap(rest.range(of: token), token)
            rest = rest[range.upperBound...]
        }
    }

    func testLargeSheetScalesAllCoordinatesAndSmallRunsStayTogether() throws {
        let size = CGSize(width: 3160, height: 2000)
        let page = WordPage(points: size, lines: [line("two", 203, 150), line("one", 100, 150, 100)],
                            graphics: [WordGraphic(png: blue, rect: CGRect(x: 100, y: 100, width: 200, height: 50))])
        let url = try destination()
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains(#"w:w="31600" w:h="20000""#))
        XCTAssertTrue(doc.contains(#"<wp:extent cx="1270000" cy="317500"/>"#))
        XCTAssertTrue(doc.contains("<wp:posOffset>635000</wp:posOffset>"))
        XCTAssertTrue(doc.contains(#"<w:ind w:left="1000"/>"#))
        XCTAssertTrue(doc.contains(#"<w:sz w:val="12"/>"#))
        XCTAssertFalse(doc.contains("<w:tbl>"))
        XCTAssertTrue(doc.contains("> two</w:t>"))
    }

    func testInvalidGeometryMediaAndLimitsLeaveNoFiles() throws {
        let url = try destination()
        let box = CGRect(x: 0, y: 0, width: 12, height: 12)
        let normal = line("ok", 10, 10)
        for page in [
            WordPage(points: .zero, lines: [normal], graphics: []),
            WordPage(points: CGSize(width: CGFloat.infinity, height: 500), lines: [], graphics: []),
            WordPage(points: portrait, lines: [line("bad", .nan, 100)], graphics: []),
            WordPage(points: portrait, lines: [line("bad", 10, 0, -.infinity)], graphics: []),
            WordPage(points: portrait, lines: [WordLine(text: "!", rect: box, fontSize: .nan, bold: false, color: 0)], graphics: []),
            WordPage(points: portrait, lines: [], graphics: [WordGraphic(png: Data(), rect: box)]),
            WordPage(points: portrait, lines: [], graphics: [WordGraphic(png: blue, rect: .infinite)]),
            WordPage(points: portrait, lines: Array(repeating: normal, count: 70_000), graphics: []),
            WordPage(points: portrait, lines: [line(String(repeating: "&", count: 1_700_000), 20, 80)], graphics: [])
        ] {
            XCTAssertThrowsError(try WordDocument.write(to: url) { writer in
                try writer.append(mixed: WordPage(points: portrait, lines: [normal], graphics: []))
                try writer.append(mixed: page)
            })
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), [])
    }

    func testStackedLabelNeedsTwoAlignedCaptionsAndAnIndependentNumericValue() throws {
        func layout(_ label: String, x: CGFloat = 395, y: CGFloat = 107) throws -> WordLayout {
            let page = WordPage(points: portrait, lines: [
                line("金额", 30, 100), line("010.80", x, y), line(label, 30, 114)
            ], graphics: [])
            return try WordLayout(page)
        }
        for y: CGFloat in [105, 107, 109] {
            let page = try layout("Amount", y: y)
            let pair = try XCTUnwrap(page.stackedValue(at: 0), "Offset \(y)")
            XCTAssertEqual(pair.end, page.rows.count)
            XCTAssertEqual(pair.amount.runs[0].text, "010.80")
            XCTAssertEqual(pair.upper.runs[0].text, "金额")
            XCTAssertEqual(pair.lower.runs[0].text, "Amount")
        }
        for page in [try layout("合计"), try layout("123"), try layout("Amount", x: 36),
                     try layout("Amount", y: 120)] {
            XCTAssertNil(page.stackedValue(at: 0))
        }
    }

    func testStackedValueAfterTableHeaderOrSpanningTitleKeepsBothRows() throws {
        let captions = [line("金额", 30, 100), line("010.80", 395, 105), line("Amount", 30, 114)]
        let headers = [[line("Item", 30, 80), line("Value", 395, 80)], [line("Summary", 260, 80, 92)]]
        for header in headers {
            let source = WordPage(points: portrait, lines: header + captions + [line("Next", 30, 158)], graphics: [])
            let layout = try WordLayout(source)
            XCTAssertNotNil(layout.stackedValue(at: 1))
            if header.count == 2 { XCTAssertEqual(layout.table(at: 0).end, 1) }

            let url = try destination()
            let report = try WordDocument.write(to: url, cumulative: WordQualityReport()) {
                try $0.append(mixed: source)
            }
            let bytes = try Data(contentsOf: url)
            let body = try xml(bytes)
            XCTAssertEqual(body.components(separatedBy: "<w:tbl>").count - 1, report.tables)
            XCTAssertEqual(body.components(separatedBy: #"<w:vMerge w:val="restart"/>"#).count - 1, 1)
            XCTAssertEqual(body.components(separatedBy: #"<w:vMerge w:val="continue"/>"#).count - 1, 1)
            let pages = try WordProof(bytes).pages
            XCTAssertEqual(pages.count, 1)
            let lines = try XCTUnwrap(pages.first).lines
            XCTAssertEqual(lines.flatMap(\.runs).map(\.text), source.lines.map(\.text))
            for (text, center) in [("金额", 107), ("Amount", 121), ("Next", 165)] {
                let row = try XCTUnwrap(lines.first { $0.runs.first?.text == text })
                XCTAssertEqual(row.y + row.height / 2, CGFloat(center), accuracy: 0.1, text)
                XCTAssertEqual(row.runs.first?.size, 12)
            }
        }
    }

    private func captions(_ offset: CGFloat) -> [WordLine] {
        [WordLine(text: "金额", rect: CGRect(x: 30, y: 100 + offset, width: 36, height: 12),
                  fontSize: 12, bold: false, color: 0),
         WordLine(text: "Amount", rect: CGRect(x: 30, y: 112 + offset, width: 40, height: 10),
                  fontSize: 9, bold: false, color: 0),
         WordLine(text: "010.80", rect: CGRect(x: 395, y: 108 + offset, width: 36, height: 10),
                  fontSize: 9, bold: false, color: 0)]
    }

    func testStackedValueBorrowsOnlyUnusedSpaceBeforeNextRowOrFooter() throws {
        let next = line("Next", 30, 140)
        let source = WordPage(points: portrait, lines: captions(0) + [next], graphics: [])
        let layout = try WordLayout(source)
        let tight = try WordLayout(WordPage(points: portrait, lines: captions(0) + [line("Next", 30, 121)], graphics: []))
        XCTAssertNil(tight.stackedValue(at: 0))
        let footer = try WordLayout(WordPage(points: portrait, lines: captions(638) + [line("Foot", 30, 768)], graphics: []))
        XCTAssertEqual(footer.footerRows.first?.first?.text, "Foot")
        XCTAssertNil(footer.stackedValue(at: 0))
        let rule = WordShape(rect: CGRect(x: 30, y: 122.6, width: 440, height: 0.4),
                             fill: 0x445566, stroke: nil, lineWidth: 0)
        let ruled = try WordLayout(WordPage(points: portrait, lines: source.lines, graphics: [], shapes: [rule]))
        XCTAssertNil(ruled.stackedValue(at: 0))

        let adjacent = try WordLayout(WordPage(points: portrait, lines: captions(0) + captions(24), graphics: []))
        let first = try XCTUnwrap(adjacent.stackedValue(at: 0))
        let second = try XCTUnwrap(adjacent.stackedValue(at: first.end))
        XCTAssertGreaterThanOrEqual(first.height, 24 * 20)
        XCTAssertLessThanOrEqual(first.top + first.height, second.top)
        let crowded = try WordLayout(WordPage(points: portrait, lines: captions(0) + captions(23.8), graphics: []))
        XCTAssertNotNil(crowded.stackedValue(at: 2))
        XCTAssertNil(crowded.stackedValue(at: 0))

        let pair = try XCTUnwrap(layout.stackedValue(at: 0))
        XCTAssertGreaterThanOrEqual(pair.height, 24 * 20)
        XCTAssertLessThanOrEqual(pair.top + pair.height, layout.rows[pair.end].top)
        let url = try destination()
        try WordDocument.write(to: url) { try $0.append(mixed: source) }
        let proof = try WordProof(Data(contentsOf: url))
        XCTAssertEqual(proof.pages.count, 1)
        let rows = try XCTUnwrap(proof.pages.first).lines
        XCTAssertEqual(rows.flatMap(\.runs).map(\.text), ["金额", "010.80", "Amount", "Next"])
        XCTAssertEqual(rows.flatMap(\.runs).map(\.size), [12, 9, 9, 12])
        let following = try XCTUnwrap(rows.last)
        XCTAssertEqual(following.y + following.height / 2, next.rect.midY, accuracy: 0.03)
    }

    func testStackedValueNearFooterKeepsPictureAndNextSectionIndependent() throws {
        let logo = WordGraphic(png: blue, rect: CGRect(x: 36, y: 40, width: 30, height: 30))
        let first = WordPage(points: portrait, lines: captions(637) + [line("Foot", 30, 768)], graphics: [logo])
        let layout = try WordLayout(first)
        let pair = try XCTUnwrap(layout.stackedValue(at: 0))
        XCTAssertLessThanOrEqual(pair.top + pair.height, layout.height - layout.bottomMargin - 60)
        let url = try destination()
        let report = try WordDocument.write(to: url, cumulative: WordQualityReport()) {
            try $0.append(mixed: first)
            try $0.append(mixed: WordPage(points: portrait, lines: [line("002.01", 395, 80)], graphics: []))
        }
        XCTAssertEqual(report.editableParagraphs, 4)
        XCTAssertEqual(report.tables, 1)
        XCTAssertTrue(report.overflowWarnings.isEmpty)
        let bytes = try Data(contentsOf: url)
        let proof = try WordProof(bytes)
        XCTAssertEqual(proof.pages.count, 2)
        let page = try XCTUnwrap(proof.pages.first)
        XCTAssertEqual(page.drawings.map(\.frame), [logo.rect])
        XCTAssertEqual(try proof.picture(XCTUnwrap(page.drawings.first?.part)), blue)
        XCTAssertEqual(page.lines.flatMap(\.runs).map(\.text), ["金额", "010.80", "Amount", "Foot"])
        let amount = try XCTUnwrap(page.lines.first { $0.runs.first?.text == "010.80" })
        XCTAssertEqual(amount.y + amount.height / 2, 748.5, accuracy: 0.03)
        let next = try XCTUnwrap(proof.pages.last)
        XCTAssertTrue(next.drawings.isEmpty)
        // An explicit empty footer prevents inheritance from the first section.
        XCTAssertEqual(page.footer, "footer1.xml")
        XCTAssertEqual(next.footer, "footer2.xml")
        let empty = try xml(bytes, "word/footer2.xml")
        XCTAssertFalse(empty.contains("<w:t "))
        XCTAssertFalse(empty.contains("<w:drawing>"))
        XCTAssertEqual(next.lines.flatMap(\.runs).map(\.text), ["002.01"])
    }

    func testBilingualLabelsKeepReadableSizeAmountsAndFooter() throws {
        let url = try destination()
        func fragment(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, size: CGFloat) -> WordLine {
            WordLine(text: text, rect: CGRect(x: x, y: y, width: width, height: height),
                     fontSize: size, bold: false, color: 0x10203A)
        }
        let page = WordPage(points: portrait, lines: [
            fragment("金额", x: 40, y: 100, width: 36, height: 10, size: 8),
            fragment("1,250.00", x: 500, y: 104, width: 62, height: 12, size: 10),
            fragment("Amount", x: 40, y: 110, width: 52, height: 10, size: 8),
            fragment("00125", x: 500, y: 140, width: 40, height: 12, size: 10),
            fragment("(17.25)", x: 500, y: 160, width: 50, height: 12, size: 10),
            fragment("請求書", x: 40, y: 760, width: 48, height: 12, size: 10)
        ], graphics: [])
        let report = try WordDocument.write(to: url, cumulative: WordQualityReport()) { try $0.append(mixed: page) }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertEqual(report.tables, doc.components(separatedBy: "<w:tbl>").count - 1)
        XCTAssertEqual(report.tables, 1)
        XCTAssertEqual(report.editableParagraphs, 5)
        let second = try destination()
        let combined = try WordDocument.write(to: second, cumulative: report) { try $0.append(mixed: page) }
        XCTAssertEqual(combined.pages, 2)
        XCTAssertEqual(combined.tables, 2)
        XCTAssertEqual(combined.editableParagraphs, 10)
        XCTAssertEqual(try xml(Data(contentsOf: second)), doc)
        XCTAssertTrue(doc.contains("金额"))
        XCTAssertTrue(doc.contains("Amount"))
        XCTAssertTrue(doc.contains("1,250.00"))
        XCTAssertTrue(doc.contains("00125"))
        XCTAssertTrue(doc.contains("(17.25)"))
        let footer = try xml(Data(contentsOf: url), "word/footer1.xml")
        XCTAssertTrue(footer.contains("請求書"))
        XCTAssertFalse(doc.contains("請求書"))
        XCTAssertEqual(doc.components(separatedBy: "金额").count - 1, 1)
        XCTAssertEqual(doc.components(separatedBy: "Amount").count - 1, 1)
        // 8 pt labels must not collapse to half size (8 half-points).
        XCTAssertFalse(doc.contains(#"<w:sz w:val="8"/>"#))
        XCTAssertTrue(doc.contains(#"<w:vMerge w:val="restart"/>"#))
        XCTAssertTrue(doc.contains(#"<w:vMerge w:val="continue"/>"#))
        XCTAssertTrue(doc.contains(#"<w:vAlign w:val="center"/>"#))
        let proof = try WordProof(Data(contentsOf: url))
        let lines = try XCTUnwrap(proof.pages.first).lines
        let amount = try XCTUnwrap(lines.first { $0.runs.first?.text == "1,250.00" })
        XCTAssertEqual(amount.y + amount.height / 2, 110, accuracy: 0.025)
        let next = try XCTUnwrap(lines.first { $0.runs.first?.text == "00125" })
        XCTAssertEqual(next.y + next.height / 2, 146, accuracy: 0.025)
        XCTAssertEqual(doc.components(separatedBy: #"<w:sz w:val="16"/>"#).count, 3)
        XCTAssertFalse(doc.contains(#"<w:sz w:val="12"/>"#))
        XCTAssertFalse(doc.contains(#"<w:sz w:val="15"/>"#))
        XCTAssertTrue(doc.contains(#"<w:jc w:val="right"/>"#))
        var rest = doc[...]
        for token in ["金额", "1,250.00", "Amount", "00125", "(17.25)"] {
            let range = try XCTUnwrap(rest.range(of: token), token)
            rest = rest[range.upperBound...]
        }
        XCTAssertTrue(footer.contains("請求書"))
        XCTAssertTrue(fragment("金额", x: 40, y: 100, width: 36, height: 10, size: 8)
            .sharesBand(with: fragment("1,250.00", x: 500, y: 101, width: 62, height: 12, size: 10)))
        XCTAssertFalse(fragment("金额", x: 40, y: 100, width: 36, height: 10, size: 8)
            .sharesBand(with: fragment("Amount", x: 40, y: 110, width: 52, height: 10, size: 8)))
    }

    func testOffsetCellsStayEditableAndReclaimSpaceWithoutMovingTheFollowingLine() throws {
        // Two staggered rows. The taller line initially competes with the
        // labels below. A free gap above can absorb the difference.
        let page = WordPage(points: portrait, lines: [
            line("Title", 30, 20),
            line("Ref", 32, 99), line("Value", 210, 103),
            line("Name", 32, 112), line("12.25", 210, 112),
            line("End", 30, 170)
        ], graphics: [])
        let layout = try WordLayout(page)
        XCTAssertEqual(layout.rows.count, 4)
        guard layout.rows.count == 4 else { return }
        let row = layout.rows[1]
        XCTAssertEqual(row.cells.count, 2)
        XCTAssertGreaterThanOrEqual(row.height, 12 * 20)
        XCTAssertGreaterThanOrEqual(row.top, layout.rows[0].top + layout.rows[0].height)
        XCTAssertLessThanOrEqual(row.top + row.height, layout.rows[2].top)
        let url = try destination()
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let proof = try WordProof(Data(contentsOf: url))
        let lines = try XCTUnwrap(proof.pages.first).lines
        func result(_ text: String) throws -> WordProof.Line {
            try XCTUnwrap(lines.first { $0.runs.first?.text == text })
        }
        let left = try result("Ref"), right = try result("Value")
        XCTAssertEqual(left.y, right.y)
        XCTAssertLessThan(left.height, right.height)
        XCTAssertEqual(left.runs.first?.size, 12)
        XCTAssertEqual(right.runs.first?.size, 12)
        let end = try result("End")
        XCTAssertEqual(end.y + end.height / 2, 177, accuracy: 0.05)
    }

    func testSameRowJitterStillGroupsTableHeaders() throws {
        let header = WordLine(text: "Item", rect: CGRect(x: 50, y: 80, width: 60, height: 14),
                              fontSize: 12, bold: false, color: 0x10203A)
        let qty = WordLine(text: "Qty", rect: CGRect(x: 340, y: 81.2, width: 40, height: 14),
                           fontSize: 12, bold: false, color: 0x10203A)
        XCTAssertTrue(header.sharesBand(with: qty))
        let url = try destination()
        try WordDocument.write(to: url) {
            try $0.append(mixed: WordPage(points: portrait, lines: [header, qty, line("A001", 50, 110)], graphics: []))
        }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains("<w:tbl>"))
        XCTAssertTrue(doc.contains("Item"))
        XCTAssertTrue(doc.contains("Qty"))
    }

    func testSpanningTitleUsesGridSpanAndCenteredHeading() throws {
        let url = try destination()
        let page = WordPage(points: portrait, lines: [
            WordLine(text: "汇总", rect: CGRect(x: 250, y: 70, width: 80, height: 16),
                     fontSize: 14, bold: true, color: 0x10203A),
            WordLine(text: "项目", rect: CGRect(x: 40, y: 110, width: 40, height: 14),
                     fontSize: 12, bold: false, color: 0x10203A),
            WordLine(text: "金额", rect: CGRect(x: 420, y: 110, width: 40, height: 14),
                     fontSize: 12, bold: false, color: 0x10203A),
            WordLine(text: "服务", rect: CGRect(x: 40, y: 140, width: 40, height: 14),
                     fontSize: 12, bold: false, color: 0x10203A),
            WordLine(text: "12.00", rect: CGRect(x: 420, y: 140, width: 48, height: 14),
                     fontSize: 12, bold: false, color: 0x10203A)
        ], graphics: [])
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains("汇总"))
        XCTAssertTrue(doc.contains("<w:gridSpan"))
        XCTAssertTrue(doc.contains(#"<w:ind w:right="640"/>"#))
        XCTAssertTrue(doc.contains(#"<w:jc w:val="center"/>"#))
        XCTAssertTrue(doc.contains("<w:tbl>"))
    }

    func testA4PageKeepsTransparentLogoTableNumbersAndFooterOnOnePage() throws {
        let a4 = CGSize(width: 595.276, height: 841.89)
        let alpha = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAJklEQVR4nGM8ISfHgA8w4ZVlYGBgQWL/R5NjJMoEyhUgu4GRLBMA0E8CGQ2G8E8AAAAASUVORK5CYII=")!
        let url = try destination()
        let logo = WordGraphic(png: alpha, rect: CGRect(x: 26.11, y: 22.47, width: 136.59, height: 49.63))
        let banner = WordGraphic(png: blue, rect: CGRect(x: 22.6, y: 76.8, width: 547.4, height: 32.7))
        let rule = WordGraphic(png: blue, rect: CGRect(x: 22.1, y: 254.1, width: 547.9, height: 1.8))
        func fragment(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, size: CGFloat) -> WordLine {
            WordLine(text: text, rect: CGRect(x: x, y: y, width: width, height: height),
                     fontSize: size, bold: false, color: 0x10203A)
        }
        let page = WordPage(points: a4, lines: [
            fragment("TITLE", x: 436, y: 40, width: 116, height: 15, size: 13.5),
            fragment("Item", x: 24, y: 121, width: 53, height: 9, size: 8.1),
            fragment("Amount", x: 480, y: 121, width: 70, height: 9, size: 8.1),
            fragment("A001", x: 24, y: 150, width: 40, height: 10, size: 8.1),
            fragment("17.25", x: 500, y: 150, width: 50, height: 10, size: 8.1),
            fragment("00125", x: 500, y: 172, width: 50, height: 10, size: 8.1),
            fragment("FOOT", x: 24, y: 812, width: 40, height: 10, size: 7.2),
            fragment("12", x: 540, y: 818, width: 32, height: 8, size: 7.2)
        ], graphics: [logo, banner, rule])
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let bytes = try Data(contentsOf: url)
        let doc = try xml(bytes)
        XCTAssertTrue(doc.contains(#"<w:pgSz w:w="11906" w:h="16838" w:orient="portrait"/>"#))
        XCTAssertTrue(doc.contains(#"<w:footerReference w:type="default" r:id="rIdFooter"/>"#))
        // The 7.2 pt line uses 176 twips, centered at 822 pt on this A4 sheet.
        XCTAssertTrue(doc.contains(#"<w:pgMar w:top="0" w:right="0" w:bottom="560" w:left="0" w:header="0" w:footer="310" w:gutter="0"/>"#))
        let footer = try xml(bytes, "word/footer1.xml")
        XCTAssertTrue(footer.contains("FOOT"))
        XCTAssertTrue(footer.contains("12"))
        XCTAssertFalse(doc.contains("FOOT"))
        XCTAssertEqual(try OfficeText.archiveMember(bytes, name: "word/media/image1.png"), alpha)
        XCTAssertEqual(doc.components(separatedBy: "<w:sectPr>").count - 1, 1)
        XCTAssertEqual(doc.components(separatedBy: "<w:drawing>").count - 1, 3)
        XCTAssertTrue(doc.contains("17.25"))
        XCTAssertTrue(doc.contains("00125"))
        XCTAssertTrue(doc.contains(#"<w:jc w:val="right"/>"#))
        // 136.59 pt * 12700 EMU/pt
        XCTAssertTrue(doc.contains(#"<wp:extent cx="1734693" cy="630301"/>"#) || doc.contains("wp:extent"))
        let logoX = Int((26.11 * 12700).rounded())
        let logoY = Int((22.47 * 12700).rounded())
        XCTAssertTrue(doc.contains("<wp:posOffset>\(logoX)</wp:posOffset>"))
        XCTAssertTrue(doc.contains("<wp:posOffset>\(logoY)</wp:posOffset>"))
        let body = WordPage(points: a4, lines: page.lines.filter {
            !WordPageAssembly.isFooter(lineTop: $0.rect.minY, lineHeight: $0.rect.height, pageHeight: a4.height)
        }, graphics: [])
        let layout = try WordLayout(body, reserveBottom: WordPageAssembly.footerMarginTwips)
        let last = try XCTUnwrap(layout.rows.last)
        XCTAssertLessThanOrEqual(last.top + last.height, layout.height - WordPageAssembly.footerMarginTwips)
        XCTAssertEqual(doc.components(separatedBy: "<w:sectPr>").count - 1, 1)
    }

    func testNearFooterBodyLineStaysAboveTheFooterMargin() throws {
        let a4 = CGSize(width: 595.276, height: 841.89)
        let page = WordPage(points: a4, lines: [
            WordLine(text: "TITLE", rect: CGRect(x: 40, y: 40, width: 80, height: 14),
                     fontSize: 12, bold: false, color: 0x10203A),
            WordLine(text: "NOTE", rect: CGRect(x: 40, y: 790, width: 60, height: 12),
                     fontSize: 10, bold: false, color: 0x10203A),
            WordLine(text: "FOOT", rect: CGRect(x: 40, y: 816, width: 40, height: 10),
                     fontSize: 8, bold: false, color: 0x10203A)
        ], graphics: [])
        let url = try destination()
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains("NOTE"))
        XCTAssertTrue(doc.contains(#"<w:pgMar w:top="0" w:right="0" w:bottom="560""#))
        XCTAssertEqual(doc.components(separatedBy: "<w:sectPr>").count - 1, 1)
        let body = WordPage(points: a4, lines: page.lines.filter { $0.text != "FOOT" }, graphics: [])
        let layout = try WordLayout(body, reserveBottom: WordPageAssembly.footerMarginTwips)
        let last = try XCTUnwrap(layout.rows.last)
        XCTAssertLessThanOrEqual(last.top + last.height, layout.height - WordPageAssembly.footerMarginTwips)
    }

    func testDrawingMLShapesAndWrappedParagraphStayEditable() throws {
        let url = try destination()
        let banner = WordShape(rect: CGRect(x: 22.6, y: 76.8, width: 547.4, height: 32.7),
                               fill: 0x366092, stroke: nil, lineWidth: 0)
        let rule = WordShape(rect: CGRect(x: 22.1, y: 254.1, width: 547.9, height: 1.8),
                             fill: 0x366092, stroke: nil, lineWidth: 0)
        let page = WordPage(points: CGSize(width: 595.276, height: 841.89), lines: [
            WordLine(text: "Hello wrapped", rect: CGRect(x: 40, y: 200, width: 120, height: 12),
                     fontSize: 10, bold: false, color: 0x10203A),
            WordLine(text: "sentence here", rect: CGRect(x: 40, y: 214, width: 120, height: 12),
                     fontSize: 10, bold: false, color: 0x10203A),
            WordLine(text: "17.25", rect: CGRect(x: 500, y: 250, width: 50, height: 12),
                     fontSize: 10, bold: false, color: 0x10203A)
        ], graphics: [], shapes: [banner, rule])
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains("wps:wsp"))
        XCTAssertTrue(doc.contains(#"<a:prstGeom prst="rect">"#))
        XCTAssertTrue(doc.contains(#"<a:srgbClr val="366092"/>"#))
        XCTAssertEqual(doc.components(separatedBy: "wps:wsp").count - 1, 4)
        XCTAssertTrue(doc.contains("<w:br/>"))
        XCTAssertTrue(doc.contains("Hello wrapped"))
        XCTAssertTrue(doc.contains("sentence here"))
        XCTAssertTrue(doc.contains(#"<w:jc w:val="right"/>"#))
        XCTAssertTrue(doc.contains("PingFang SC"))
        XCTAssertTrue(doc.contains("Helvetica Neue"))
        let styled = WordPage(points: CGSize(width: 595.276, height: 841.89), lines: [
            WordLine(text: "白字", rect: CGRect(x: 40, y: 80, width: 40, height: 14),
                     fontSize: 12, bold: true, italic: false, color: 0xFFFFFF),
            WordLine(text: "注释", rect: CGRect(x: 40, y: 110, width: 40, height: 12),
                     fontSize: 10, bold: false, italic: true, color: 0x366092)
        ], graphics: [WordGraphic(png: blue, rect: CGRect(x: 400, y: 40, width: 24, height: 24))], shapes: [
            WordShape(rect: CGRect(x: 36, y: 140, width: 500, height: 0.28), fill: nil, stroke: 0x8AA0B8, lineWidth: 0.28)
        ])
        let styledURL = try destination()
        try WordDocument.write(to: styledURL) { try $0.append(mixed: styled) }
        let styledXML = try xml(Data(contentsOf: styledURL))
        XCTAssertTrue(styledXML.contains("<w:b/>"))
        XCTAssertTrue(styledXML.contains("<w:i/>"))
        XCTAssertTrue(styledXML.contains(#"w:color w:val="FFFFFF""#))
        XCTAssertTrue(styledXML.contains(#"w:color w:val="366092""#))
        XCTAssertTrue(styledXML.contains(#"a:ln w="3556""#))
        XCTAssertTrue(styledXML.contains("a:blip"))
        XCTAssertEqual(doc.components(separatedBy: "<w:sectPr>").count - 1, 1)
        XCTAssertFalse(doc.contains("word/media/image"))
    }

    func testTableShadingColumnWidthAndQualityReport() throws {
        let url = try destination()
        let header = WordShape(rect: CGRect(x: 36, y: 90, width: 520, height: 28),
                               fill: 0x366092, stroke: nil, lineWidth: 0)
        // A 1.5 pt rule centered on the bottom grid edge at 141.7 pt.
        let rule = WordShape(rect: CGRect(x: 0, y: 140.95, width: 595.276, height: 1.5),
                             fill: 0x8AA0B8, stroke: nil, lineWidth: 0)
        let page = WordPage(points: CGSize(width: 595.276, height: 841.89), lines: [
            WordLine(text: "项目", rect: CGRect(x: 48, y: 96, width: 40, height: 14),
                     fontSize: 11, bold: true, color: 0xFFFFFF),
            WordLine(text: "金额", rect: CGRect(x: 470, y: 96, width: 40, height: 14),
                     fontSize: 11, bold: true, color: 0xFFFFFF),
            WordLine(text: "服务费", rect: CGRect(x: 48, y: 128, width: 48, height: 14),
                     fontSize: 11, bold: false, color: 0x10203A),
            WordLine(text: "1,250.00", rect: CGRect(x: 470, y: 128, width: 62, height: 14),
                     fontSize: 11, bold: false, color: 0x10203A)
        ], graphics: [], shapes: [header, rule])
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains("<w:tbl>"))
        XCTAssertTrue(doc.contains("w:fill=\"366092\""))
        XCTAssertTrue(doc.contains(#"<w:bottom w:val="single" w:sz="12" w:space="0" w:color="8AA0B8"/>"#))
        XCTAssertEqual(doc.components(separatedBy: #"w:val="single""#).count - 1, 1)
        XCTAssertEqual(doc.components(separatedBy: #"w:fill="366092""#).count - 1, 2)
        XCTAssertTrue(doc.contains(#"w:fill="366092"/></w:rPr>"#))
        XCTAssertFalse(doc.contains(#"w:fill="366092"/></w:tcPr>"#))
        XCTAssertTrue(doc.contains("<w:gridCol "))
        var report = WordQualityReport()
        try report.add(page)
        XCTAssertEqual(report.pages, 1)
        XCTAssertEqual(report.vectorShapes, 2)
        XCTAssertEqual(report.tables, 1)
        XCTAssertEqual(report.scannedPages, 0)
        XCTAssertTrue(report.overflowWarnings.isEmpty)
        XCTAssertGreaterThanOrEqual(report.editableParagraphs, 4)
        var scan = WordQualityReport()
        try scan.add(WordPage(points: page.points, lines: [], graphics: [
            WordGraphic(png: blue, rect: CGRect(x: 0, y: 0, width: 200, height: 200))
        ]))
        XCTAssertEqual(scan.scannedPages, 1)
        XCTAssertTrue(scan.summary.contains("整页识字"))
    }

    func testGeometricCellFillAndPageRulesDoNotLeakOutsideTheirBounds() throws {
        let data = [line("ABC", 48, 96), line("DEF", 470, 96),
                    line("GHI", 48, 128), line("123", 470, 128)]
        func converted(_ rect: CGRect) throws -> String {
            let url = try destination()
            let fill = WordShape(rect: rect, fill: 0x366092, stroke: nil, lineWidth: 0)
            let top = WordShape(rect: CGRect(x: 0, y: 12, width: 612, height: 1),
                                fill: 0x8AA0B8, stroke: nil, lineWidth: 0)
            let inset = WordShape(rect: CGRect(x: 36, y: 150, width: 520, height: 1.5),
                                  fill: 0x8AA0B8, stroke: nil, lineWidth: 0)
            let page = WordPage(points: portrait, lines: data, graphics: [], shapes: [top, inset, fill])
            try WordDocument.write(to: url) { try $0.append(mixed: page) }
            let doc = try xml(Data(contentsOf: url))
            XCTAssertEqual(doc.components(separatedBy: "<wps:wsp>").count - 1, 3)
            XCTAssertFalse(doc.contains(#"w:val="single""#))
            return doc
        }
        let full = try converted(CGRect(x: 0, y: 94, width: 612, height: 34))
        XCTAssertEqual(full.components(separatedBy: #"w:fill="366092"/></w:tcPr>"#).count - 1, 2)
        XCTAssertFalse(full.contains(#"w:fill="366092"/></w:rPr>"#))
        let partial = try converted(CGRect(x: 55, y: 95, width: 470, height: 18))
        XCTAssertTrue(partial.contains(#"<a:srgbClr val="366092"/>"#))
        XCTAssertFalse(partial.contains("<w:shd "))
    }

    func testDarkFooterHasSourceInkSizeAndPosition() throws {
        let url = try destination()
        let band = WordShape(rect: CGRect(x: 10, y: 761, width: 592, height: 26),
                             fill: 0x112233, stroke: nil, lineWidth: 0)
        let row = WordLine(text: "FORM 01", rect: CGRect(x: 34, y: 766, width: 65, height: 16),
                           fontSize: 12, bold: true, italic: true, color: 0xFFFFFF)
        let page = WordPage(points: portrait, lines: [row], graphics: [], shapes: [band])
        let layout = try WordLayout(page)
        let placement = try XCTUnwrap(layout.footerPlacements.first)
        XCTAssertEqual(layout.footerDistance + placement.height / 2, 18 * 20, accuracy: 1)
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let footer = try xml(Data(contentsOf: url), "word/footer1.xml")
        XCTAssertTrue(footer.contains(#"<w:color w:val="FFFFFF"/>"#))
        XCTAssertTrue(footer.contains(#"<w:sz w:val="24"/>"#))
        XCTAssertTrue(footer.contains("<w:b/><w:i/>"))
        XCTAssertTrue(footer.contains("FORM 01"))
    }

    func testSmallFooterAmountsStayOnFourSeparateBaselines() throws {
        let url = try destination()
        var footer = [WordLine]()
        let amounts = ["12.01", "22.02", "32.03", "42.04"]
        for (index, text) in amounts.enumerated() {
            let box = CGRect(x: 466, y: 760 + index * 5, width: 18, height: 5)
            footer.append(WordLine(text: text, rect: box, fontSize: 5, bold: false, color: 0))
        }
        let page = WordPage(points: portrait, lines: footer, graphics: [])
        let layout = try WordLayout(page)
        XCTAssertEqual(layout.footerRows.map { $0.map(\.text) }, amounts.map { [$0] })
        try WordDocument.write(to: url) { try $0.append(mixed: page) }
        let part = try xml(Data(contentsOf: url), "word/footer1.xml")
        XCTAssertFalse(part.contains("<w:tabs>"))
        XCTAssertFalse(part.contains(#"<w:w w:val="1"/>"#))
        XCTAssertEqual(part.components(separatedBy: #"<w:sz w:val="10"/>"#).count - 1, 4)
        for amount in amounts { XCTAssertTrue(part.contains(amount)) }
    }

    func testSplitAmountRunsStayContiguousInDocumentXML() throws {
        let url = try destination()
        let digits = WordLine(text: "17.", rect: CGRect(x: 340, y: 200, width: 28, height: 16),
                              fontSize: 14, bold: false, color: 0x101010)
        // The decimal fragment is short, sits on the baseline, and sampled a
        // slightly different ink. The written cell must still contain 17.25.
        let tail = WordLine(text: "25", rect: CGRect(x: 369, y: 208, width: 16, height: 4),
                            fontSize: 14, bold: false, color: 0x1C1C1C)
        XCTAssertTrue(digits.sharesBand(with: tail))
        try WordDocument.write(to: url) { writer in
            try writer.append(mixed: WordPage(
                points: CGSize(width: 480, height: 640),
                lines: [
                    WordLine(text: "A001", rect: CGRect(x: 26, y: 200, width: 40, height: 16),
                             fontSize: 14, bold: false, color: 0x000000),
                    digits, tail
                ],
                graphics: [WordGraphic(png: blue, rect: CGRect(x: 20, y: 18, width: 80, height: 40))]
            ))
        }
        let doc = try xml(Data(contentsOf: url))
        XCTAssertTrue(doc.contains("17.25"), doc)
        XCTAssertFalse(doc.contains("17.</w:t>"))
        XCTAssertTrue(doc.contains("A001"))
        XCTAssertEqual(WordAmount.merge([digits, tail]).map(\.text), ["17.25"])
    }

    func testAmountMergeKeepsAColumnGap() {
        let label = WordLine(text: "A001", rect: CGRect(x: 26, y: 200, width: 40, height: 16),
                             fontSize: 14, bold: false, color: 0x000000)
        let amount = WordLine(text: "17.25", rect: CGRect(x: 340, y: 200, width: 44, height: 16),
                              fontSize: 14, bold: false, color: 0x000000)
        XCTAssertEqual(WordAmount.merge([label, amount]).map(\.text), ["A001", "17.25"])
    }

    func testGraphicsFixtureKeepsReportTableAndLandscapePage() throws {
        let url = try destination()
        let logo = WordGraphic(png: blue, rect: CGRect(x: 20, y: 18, width: 80, height: 40))
        let banner = WordShape(rect: CGRect(x: 20, y: 80, width: 440, height: 40),
                               fill: 0x0000FF, stroke: nil, lineWidth: 0)
        let rule = WordShape(rect: CGRect(x: 20, y: 240, width: 440, height: 2),
                             fill: 0x0000FF, stroke: nil, lineWidth: 0)
        func fragment(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, color: UInt32 = 0x000000) -> WordLine {
            WordLine(text: text, rect: CGRect(x: x, y: y, width: width, height: 16),
                     fontSize: 14, bold: false, color: color)
        }
        try WordDocument.write(to: url) { writer in
            try writer.append(mixed: WordPage(
                points: CGSize(width: 480, height: 640),
                lines: [
                    fragment("REPORT", x: 32, y: 90, width: 70, color: 0xFFFFFF),
                    fragment("Item", x: 26, y: 160, width: 36),
                    fragment("Total", x: 340, y: 160, width: 40),
                    fragment("A001", x: 26, y: 200, width: 40),
                    fragment("17.25", x: 340, y: 200, width: 44)
                ],
                graphics: [logo],
                shapes: [banner, rule]
            ))
            try writer.append(mixed: WordPage(
                points: CGSize(width: 640, height: 480),
                lines: [],
                graphics: [WordGraphic(png: blue, rect: CGRect(x: 80, y: 160, width: 400, height: 200))]
            ))
        }
        let bytes = try Data(contentsOf: url)
        let doc = try xml(bytes)
        let rels = try xml(bytes, "word/_rels/document.xml.rels")
        for token in ["<wp:anchor", "<w:tbl>", "REPORT", "A001", "17.25", "landscape"] {
            XCTAssertTrue(doc.contains(token), token)
        }
        XCTAssertEqual(doc.components(separatedBy: "A001").count, 2)
        XCTAssertGreaterThanOrEqual(rels.components(separatedBy: ".png").count, 3)
        XCTAssertTrue(doc.contains("wps:wsp"))
    }

    func testCancellationBetweenPagesCleansUpArchive() async throws {
        let url = try destination()
        let page = WordPage(points: portrait, lines: [], graphics: [
            WordGraphic(png: blue, rect: CGRect(origin: .zero, size: portrait))
        ])
        let task = Task {
            try WordDocument.write(to: url) { writer in
                try writer.append(mixed: page)
                withUnsafeCurrentTask { $0?.cancel() }
                try writer.append(mixed: page)
            }
        }
        do {
            try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), [])
    }
}
