import Foundation

/// WordprocessingML for editable text and tables. Layout pages
/// embed one JPEG at a time and retain their orientation without holding all rasters.
enum WordDocument {
    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let rels = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let word = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    private static let drawing = "http://schemas.openxmlformats.org/drawingml/2006"
    private static let namespaces = """
        xmlns:w="\(word)" xmlns:r="\(office)" xmlns:wp="\(drawing)/wordprocessingDrawing" xmlns:a="\(drawing)/main" xmlns:pic="\(drawing)/picture"
        """
    // Retain the iOS typefaces on Apple devices. The OOXML family and
    // alternate names guide readers without them to sans-serif substitutes.
    // Only names are included. The document embeds no fonts or external URLs.
    private static let layoutFonts = """
        <w:fonts xmlns:w="\(word)">
        <w:font w:name="Helvetica Neue"><w:altName w:val="Arial"/><w:charset w:val="00"/>
        <w:family w:val="swiss"/><w:pitch w:val="variable"/></w:font>
        <w:font w:name="PingFang SC"><w:altName w:val="Microsoft YaHei"/><w:charset w:val="86"/>
        <w:family w:val="swiss"/><w:pitch w:val="variable"/></w:font>
        </w:fonts>
        """
    static let xmlLimit = 8 * 1024 * 1024
    private static let pageWidth = 12_240 // twips
    private static let margin = 1_440
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    static let large = Failure("正文过长，请分段提取页面后再转 Word。")
    static let invalid = Failure("无法写出完整 Word 文档，请检查所选页面和可用空间。")

    struct Writer {
        fileprivate var archive: OfficeArchive
        fileprivate var text = ""
        fileprivate var hasEditableContent = false
        fileprivate var sizes: [CGSize] = []
        fileprivate var count = 0
        fileprivate var mixedSection: String?
        fileprivate var usesLayoutFonts = false
        fileprivate var graphicCount = 0
        fileprivate var footerGraphicIDs = Set<Int>()
        fileprivate var drawingCount = 0
        fileprivate(set) var quality = WordQualityReport()
        fileprivate var footerCount = 0

        mutating func append(text input: String) throws {
            try Task.checkCancellation()
            guard sizes.isEmpty, mixedSection == nil, input.utf8.count <= xmlLimit else { throw large }
            let lines = input.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            guard lines.count < 60_000 else { throw large }
            for (i, line) in lines.enumerated() {
                if i % 128 == 0 { try Task.checkCancellation() }
                let pageBreak = count > 0 && i == 0 ? "<w:pageBreakBefore/>" : ""
                text += """
                    <w:p><w:pPr>\(pageBreak)<w:spacing w:before="0" w:after="0" w:line="264" w:lineRule="auto"/></w:pPr><w:r><w:rPr><w:sz w:val="24"/></w:rPr><w:t xml:space="preserve">
                    """
                try appendRunText(line)
                text += "</w:t></w:r></w:p>"
                guard text.utf8.count <= xmlLimit else { throw large }
            }
            count += 1
        }

        /// Text pages already split paragraphs. Inside a cell, keep breaks in the same run.
        private mutating func appendRunText(_ input: some StringProtocol) throws {
            if try Self.appendRunText(input, to: &text) { hasEditableContent = true }
        }

        private static func appendRunText(_ input: some StringProtocol, to text: inout String) throws -> Bool {
            guard input.utf8.count <= xmlLimit else { throw large }
            var visible = false
            var previous: Unicode.Scalar?
            for (index, scalar) in input.unicodeScalars.enumerated() {
                if index % 16_384 == 0 { try Task.checkCancellation() }
                defer { previous = scalar }
                switch scalar {
                case "\n" where previous == "\r": continue
                case "\r", "\n": text += #"</w:t><w:br/><w:t xml:space="preserve">"#
                case "\t": text += #"</w:t><w:tab/><w:t xml:space="preserve">"#
                case "&": text += "&amp;"
                case "<": text += "&lt;"
                case ">": text += "&gt;"
                default:
                    guard scalar.value >= 32, scalar.value != 0xfffe, scalar.value != 0xffff else { continue }
                    text.unicodeScalars.append(scalar)
                }
                if !scalar.properties.isWhitespace { visible = true }
                guard text.utf8.count <= xmlLimit else { throw large }
            }
            return visible
        }

        /// Claim a whole rectangle or none of it. Only the current rows contain
        /// reviewed text, and no merge may cover an edit outside its top-left cell.
        private func mergeMap(_ table: ExtractedTable) throws -> [[Int?]] {
            var map = Array(repeating: Array<Int?>(repeating: nil, count: table.width), count: table.rows.count)
            for (index, cell) in table.merged.enumerated() {
                try Task.checkCancellation()
                let rows = cell.rows, columns = cell.columns
                guard rows.lowerBound >= 0, rows.upperBound < table.rows.count,
                      columns.lowerBound >= 0, columns.upperBound < table.width,
                      rows.count > 1 || columns.count > 1 else { continue }
                let safe = rows.allSatisfy { r in
                    columns.allSatisfy { c in
                        let anchor = r == rows.lowerBound && c == columns.lowerBound
                        return map[r][c] == nil && (anchor || table.rows[r][c].isEmpty)
                    }
                }
                guard safe else { continue }
                for r in rows {
                    for c in columns { map[r][c] = index }
                }
            }
            return map
        }

        fileprivate mutating func append(table: ExtractedTable) throws {
            try Task.checkCancellation()
            let width = table.width
            guard (1...500).contains(table.rows.count), (1...63).contains(width),
                  table.rows.allSatisfy({ $0.count == width }) else {
                throw Failure("\(table.title) 需要 1 至 500 行、1 至 63 列，且各行列数一致。")
            }
            let merges = try mergeMap(table)
            let available = pageWidth - 2 * margin
            // Integer boundaries keep merged widths and the grid in exact agreement.
            let edges = (0...width).map { $0 * available / width }
            if count > 0 { text += "<w:p/>" } // Word joins adjacent tables without a paragraph.
            try startTable(edges: edges, width: available, padding: 36,
                           border: #"w:val="single" w:sz="4" w:color="auto""#)
            for (r, row) in table.rows.enumerated() {
                try Task.checkCancellation()
                text += "<w:tr>"
                var c = 0
                while c < width {
                    let merge = merges[r][c].map { table.merged[$0] }
                    let span = merge?.columns.count ?? 1
                    var vertical: String?
                    if let merge, merge.rows.count > 1 {
                        vertical = r == merge.rows.lowerBound ? "restart" : "continue"
                    }
                    text += cellStart(edges, columns: c..<(c + span), vertical: vertical)
                    if row[c].isEmpty {
                        text += "<w:p/>"
                    } else {
                        text += #"<w:p><w:r><w:t xml:space="preserve">"#
                        try appendRunText(row[c])
                        text += "</w:t></w:r></w:p>"
                    }
                    text += "</w:tc>"
                    guard text.utf8.count <= xmlLimit else { throw large }
                    c += span
                }
                text += "</w:tr>"
            }
            text += "</w:tbl>"
            hasEditableContent = true // A reviewed grid is still editable if all values were cleared.
            count += 1
        }

        /// Hold back only the last section properties. Earlier sections end
        /// inside a paragraph, the final one is a direct child of w:body.
        mutating func append(mixed page: WordPage) throws {
            try Task.checkCancellation()
            guard count == 0 || mixedSection != nil else { throw invalid }
            guard page.lines.count <= 16_384, page.graphics.count + page.shapes.count <= 4092 - graphicCount else { throw large }
            guard page.lines.allSatisfy({ $0.preservedInk == nil }) else { throw invalid }
            let layout = try WordLayout(page)
            if !page.lines.isEmpty { usesLayoutFonts = true }
            quality.add(page, layout: layout)
            if let section = mixedSection {
                text += spacer(20, section: section)
            }
            // One page-relative anchor per crop, independent of the text flow.
            var footerDrawings = ""
            var footerImages = [Int]()
            text += paragraphStart(20)
            for image in page.graphics {
                try Task.checkCancellation()
                graphicCount += 1
                drawingCount += 1
                let id = graphicCount
                let drawingId = drawingCount
                try archive.add("word/media/image\(id).png", image.png)
                let unit = layout.scale * 12_700
                let x = Int((image.rect.minX * unit).rounded())
                let y = Int((image.rect.minY * unit).rounded())
                let cx = max(1, Int((image.rect.width * unit).rounded()))
                let cy = max(1, Int((image.rect.height * unit).rounded()))
                let anchor = """
                    <w:r><w:drawing><wp:anchor distT="0" distB="0" distL="0" distR="0" simplePos="0" relativeHeight="\(drawingId)" behindDoc="1" locked="0" layoutInCell="0" allowOverlap="1">
                    <wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="page"><wp:posOffset>\(x)</wp:posOffset></wp:positionH>
                    <wp:positionV relativeFrom="page"><wp:posOffset>\(y)</wp:posOffset></wp:positionV>
                    <wp:extent cx="\(cx)" cy="\(cy)"/><wp:wrapNone/><wp:docPr id="\(drawingId)" name="Image \(id)"/>
                    <a:graphic><a:graphicData uri="\(drawing)/picture"><pic:pic>
                    <pic:nvPicPr><pic:cNvPr id="\(id)" name="image\(id).png"/><pic:cNvPicPr/></pic:nvPicPr>
                    <pic:blipFill><a:blip r:embed="rId\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
                    <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm>
                    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>
                    </a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>
                    """
                // behindDoc orders a picture relative to its own text.
                // A body PNG can still paint over an already printed footer.
                if layout.footerRows.contains(where: { row in row.contains { $0.rect.intersects(image.rect) } }) {
                    footerDrawings += anchor
                    footerImages.append(id)
                } else {
                    text += anchor
                }
                guard text.utf8.count <= xmlLimit, footerDrawings.utf8.count <= xmlLimit else { throw large }
            }
            let orientation = layout.width > layout.height ? "landscape" : "portrait"
            let footerRef = try appendFooter(layout, drawings: footerDrawings, images: footerImages)
            mixedSection = """
                <w:sectPr>\(footerRef)<w:type w:val="nextPage"/><w:pgSz w:w="\(layout.width)" w:h="\(layout.height)" w:orient="\(orientation)"/>
                <w:pgMar w:top="0" w:right="0" w:bottom="\(layout.bottomMargin)" w:left="0" w:header="0" w:footer="\(layout.footerDistance)" w:gutter="0"/></w:sectPr>
                """
            count += 1
            for shape in page.shapes {
                try Task.checkCancellation()
                drawingCount += 1
                let id = drawingCount
                let unit = layout.scale * 12_700
                let x = Int((shape.rect.minX * unit).rounded())
                let y = Int((shape.rect.minY * unit).rounded())
                let cx = max(1, Int((shape.rect.width * unit).rounded()))
                let cy = max(1, Int((shape.rect.height * unit).rounded()))
                let fill = shape.fill.map { String(format: "<a:solidFill><a:srgbClr val=\"%06X\"/></a:solidFill>", $0 & 0xffffff) }
                    ?? "<a:noFill/>"
                let lineWidth = max(0, Int((shape.lineWidth * unit).rounded()))
                let stroke = shape.stroke.map {
                    "<a:ln w=\"\(max(1, lineWidth))\"><a:solidFill><a:srgbClr val=\"\(String(format: "%06X", $0 & 0xffffff))\"/></a:solidFill></a:ln>"
                } ?? "<a:ln><a:noFill/></a:ln>"
                text += """
                    <w:r><w:drawing><wp:anchor distT="0" distB="0" distL="0" distR="0" simplePos="0" relativeHeight="\(id)" behindDoc="1" locked="0" layoutInCell="0" allowOverlap="1">
                    <wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="page"><wp:posOffset>\(x)</wp:posOffset></wp:positionH>
                    <wp:positionV relativeFrom="page"><wp:posOffset>\(y)</wp:posOffset></wp:positionV>
                    <wp:extent cx="\(cx)" cy="\(cy)"/><wp:wrapNone/><wp:docPr id="\(id)" name="Shape \(id)"/>
                    <a:graphic><a:graphicData uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape">
                    <wps:wsp><wps:cNvSpPr/><wps:spPr>
                    <a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm>
                    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom>\(fill)\(stroke)
                    </wps:spPr><wps:bodyPr/></wps:wsp>
                    </a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>
                    """
                guard text.utf8.count <= xmlLimit else { throw large }
            }
            text += "</w:p>"
            var cursor = 20
            var index = 0
            while index < layout.rows.count {
                try Task.checkCancellation()
                let row = layout.rows[index]
                if let pair = layout.stackedValue(at: index) {
                    if pair.top > cursor { text += spacer(pair.top - cursor) }
                    try appendStacked(pair, layout: layout)
                    index = pair.end
                    cursor = pair.top + pair.height
                    guard text.utf8.count <= xmlLimit else { throw large }
                    continue
                }
                if row.top > cursor { text += spacer(row.top - cursor) }
                if row.cells.count == 1 {
                    let cell = row.cells[0]
                    let nextTable = index + 1 < layout.rows.count && layout.rows[index + 1].cells.count > 1
                    let wide = cell.right - cell.left > layout.width / 2
                    let centered = abs((cell.left + cell.right) / 2 - layout.width / 2) < layout.width / 6
                    if nextTable && layout.rows[index + 1].top - row.top <= row.height * 3 && (wide || centered),
                       layout.stackedValue(at: index + 1) == nil {
                        let table = layout.table(at: index + 1)
                        try appendRows(layout, range: index..<table.end, edges: table.edges, shapes: page.shapes)
                        index = table.end
                    } else {
                        try paragraph(row.cells[0], height: row.height, left: 0, right: layout.width, scale: layout.scale)
                        index += 1
                    }
                } else {
                    let table = layout.table(at: index)
                    try appendRows(layout, range: index..<table.end, edges: table.edges, shapes: page.shapes)
                    index = table.end
                }
                let last = layout.rows[index - 1]
                cursor = last.top + last.height
                guard text.utf8.count <= xmlLimit else { throw large }
            }
            guard text.utf8.count <= xmlLimit else { throw large }
        }

        private func footerID(_ number: Int) -> String {
            number == 1 ? "rIdFooter" : "rIdFooter\(number)"
        }

        private func imageLink(_ number: Int) -> String {
            let file = graphicCount > 0 ? "image\(number).png" : "page\(number).jpg"
            return """
                <Relationship Id="rId\(number)" Type="\(office)/image" Target="media/\(file)"/>
                """
        }

        /// An omitted reference inherits the previous section. After the first
        /// footer, even a page without footer text needs its own empty part.
        private mutating func appendFooter(_ layout: WordLayout, drawings: String, images: [Int]) throws -> String {
            guard !layout.footerRows.isEmpty || footerCount > 0 else { return "" }
            footerCount += 1
            if !images.isEmpty {
                footerGraphicIDs.formUnion(images)
                let links = images.map(imageLink).joined()
                try archive.add("word/_rels/footer\(footerCount).xml.rels",
                                "<Relationships xmlns=\"\(rels)\">\(links)</Relationships>")
            }
            var xml = """
                <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                <w:ftr \(namespaces)>
                """
            if layout.footerRows.isEmpty { xml += spacer(20) }
            for (i, row) in layout.footerRows.enumerated() {
                try Task.checkCancellation()
                let placement = layout.footerPlacements[i]
                if placement.before > 0 { xml += spacer(placement.before) }
                let positions = row.map { max(0, Int(($0.rect.minX * layout.scale * 20).rounded())) }
                let tabs = positions.dropFirst().map { "<w:tab w:val=\"left\" w:pos=\"\($0)\"/>" }.joined()
                let stops = tabs.isEmpty ? "" : "<w:tabs>\(tabs)</w:tabs>"
                xml += paragraphStart(placement.height, tabs: stops,
                                      alignment: "<w:ind w:left=\"\(positions[0])\"/>")
                if i == 0 { xml += drawings }
                for (index, line) in row.enumerated() {
                    let right = Int((line.rect.maxX * layout.scale * 20).rounded())
                    let cell = WordLayout.Cell(runs: [line], left: positions[index], right: right)
                    let edge = index + 1 < positions.count ? positions[index + 1] : layout.width
                    let halfPoints = cell.halfPoints(line, height: placement.height, scale: layout.scale)
                    let percent = try cell.widthPercent(available: max(1, edge - positions[index]),
                                                        height: placement.height, scale: layout.scale)
                    let style = (line.bold ? "<w:b/>" : "") + (line.italic ? "<w:i/>" : "")
                    let color = String(format: "%06X", line.color & 0xffffff)
                    let stretch = percent < 100 ? "<w:w w:val=\"\(percent)\"/>" : ""
                    xml += """
                        <w:r><w:rPr><w:rFonts w:ascii="Helvetica Neue" w:hAnsi="Helvetica Neue" w:eastAsia="PingFang SC"/>\(style)
                        <w:color w:val="\(color)"/>\(stretch)<w:sz w:val="\(halfPoints)"/></w:rPr>
                        """
                    if index > 0 { xml += "<w:tab/>" }
                    xml += #"<w:t xml:space="preserve">"#
                    _ = try Self.appendRunText(line.text, to: &xml)
                    xml += "</w:t></w:r>"
                }
                xml += "</w:p>"
            }
            xml += "</w:ftr>"
            guard xml.utf8.count <= xmlLimit else { throw large }
            try archive.add("word/footer\(footerCount).xml", xml)
            return "<w:footerReference w:type=\"default\" r:id=\"\(footerID(footerCount))\"/>"
        }

        private func paragraphStart(_ height: Int, tabs: String = "", alignment: String = "", section: String = "",
                                    markSize: Int = 2) -> String {
            """
            <w:p><w:pPr><w:widowControl w:val="0"/>\(tabs)<w:snapToGrid w:val="0"/>
            <w:spacing w:before="0" w:after="0" w:line="\(height)" w:lineRule="exact"/>
                \(alignment)<w:rPr><w:sz w:val="\(markSize)"/></w:rPr>\(section)</w:pPr>
            """
        }

        private func spacer(_ height: Int, section: String = "") -> String {
            paragraphStart(height, section: section) + "</w:p>"
        }

        /// Both reviewed tables and positioned PDF rows use the same fixed
        /// twip boundaries for the table, grid, empty cells and merged cells.
        private mutating func startTable(edges: [Int], width: Int, padding: Int, border: String,
                                         edgeRules: [String: String] = [:]) throws {
            guard edges.first == 0, edges.last == width else { throw invalid }
            text += """
                <w:tbl><w:tblPr><w:tblW w:w="\(width)" w:type="dxa"/><w:tblBorders>
                """
            for edge in ["top", "left", "bottom", "right", "insideH", "insideV"] {
                text += "<w:\(edge) \(edgeRules[edge] ?? border)/>"
            }
            text += """
                </w:tblBorders><w:tblLayout w:type="fixed"/><w:tblCellMar>
                <w:top w:w="0" w:type="dxa"/><w:left w:w="\(padding)" w:type="dxa"/>
                <w:bottom w:w="0" w:type="dxa"/><w:right w:w="\(padding)" w:type="dxa"/>
                </w:tblCellMar></w:tblPr><w:tblGrid>
                """
            for (left, right) in zip(edges, edges.dropFirst()) {
                guard right > left else { throw invalid }
                text += "<w:gridCol w:w=\"\(right - left)\"/>"
            }
            text += "</w:tblGrid>"
        }

        /// A vertically merged value stays editable independently from either
        /// caption. The two rows take exactly the source block's total height.
        private mutating func appendStacked(_ pair: WordLayout.StackedValue, layout: WordLayout) throws {
            let edges = [0, pair.split, layout.width]
            try startTable(edges: edges, width: layout.width, padding: 0, border: #"w:val="nil""#)
            for (index, cell) in [pair.upper, pair.lower].enumerated() {
                let height = (pair.height + index) / 2
                text += "<w:tr><w:trPr><w:cantSplit/><w:trHeight w:val=\"\(height)\" w:hRule=\"exact\"/></w:trPr>"
                text += cellStart(edges, columns: 0..<1)
                try paragraph(cell, height: height, left: 0, right: pair.split, scale: layout.scale)
                text += "</w:tc>"
                text += cellStart(edges, columns: 1..<2, vertical: index == 0 ? "restart" : "continue", centered: true)
                if index == 0 {
                    let leading = Int((pair.amount.runs[0].fontSize * layout.scale * 24.4).rounded())
                    try paragraph(pair.amount, height: min(pair.height, max(20, leading)),
                                  left: pair.split, right: layout.width, scale: layout.scale)
                } else {
                    text += spacer(20)
                }
                text += "</w:tc></w:tr>"
            }
            text += "</w:tbl>"
        }

        /// Prefer an actual value to a heading. Look both above and below
        /// the blank, skipping titles and other cells that span columns.
        private func columnSamples(_ rows: ArraySlice<WordLayout.Row>, edges: [Int]) throws -> [WordLayout.Cell?] {
            var samples = [WordLayout.Cell?](repeating: nil, count: edges.count - 1)
            guard rows.contains(where: { $0.cells.count < samples.count }) else { return samples }
            for row in rows where row.cells.count > 1 {
                try Task.checkCancellation()
                var column = 0
                for cell in row.cells {
                    while column + 2 < edges.count, edges[column + 1] <= cell.left { column += 1 }
                    guard cell.right <= edges[column + 1] else { continue }
                    if samples[column] == nil || (cell.endsInNumber && samples[column]?.endsInNumber == false) {
                        samples[column] = cell
                    }
                }
            }
            return samples
        }

        // A one-point spacer is suitable between blocks, but clips newly
        // typed values. Keep the row's leading and the column's writing edge.
        private func emptyCell(_ column: Int, edges: [Int], sample: WordLayout.Cell?, height: Int, scale: CGFloat) -> String {
            var alignment = ""
            var size = min(1638, max(2, height / 12))
            if let sample, let run = sample.runs.last {
                let trailing = column > 0 && sample.endsInNumber
                let side = trailing ? "right" : "left"
                let indent = trailing ? edges[column + 1] - sample.right : sample.left - edges[column]
                alignment = "<w:ind w:\(side)=\"\(indent)\"/><w:jc w:val=\"\(side)\"/>"
                size = sample.halfPoints(run, height: height, scale: scale)
            }
            return cellStart(edges, columns: column..<(column + 1))
                + paragraphStart(height, alignment: alignment, markSize: size) + "</w:p></w:tc>"
        }

        private mutating func appendRows(_ layout: WordLayout, range: Range<Int>, edges: [Int], shapes: [WordShape]) throws {
            // A page-wide rule can supply the matching editable outer edge.
            // Inset strokes and internal rules retain their exact DrawingML
            // locations. A decorative rule must never create a grid.
            let unit = layout.scale * 20
            let first = layout.rows[range.lowerBound], last = layout.rows[range.upperBound - 1]
            var rules = [String: String]()
            for shape in shapes where shape.rect.height <= 3 && shape.rect.width > 40 {
                guard let fill = shape.fill, shape.rect.minX * unit <= 1,
                      shape.rect.maxX * unit >= CGFloat(layout.width - 1) else { continue }
                let y = Int((shape.rect.midY * unit).rounded())
                let size = Int((shape.rect.height * layout.scale * 8).rounded())
                guard size >= 2 else { continue }
                let color = String(format: "%06X", fill & 0xffffff)
                let rule = "w:val=\"single\" w:sz=\"\(size)\" w:space=\"0\" w:color=\"\(color)\""
                if abs(y - first.top) <= 1 { rules["top"] = rule }
                if abs(y - last.top - last.height) <= 1 { rules["bottom"] = rule }
            }
            try startTable(edges: edges, width: layout.width, padding: 0, border: #"w:val="nil""#, edgeRules: rules)
            let samples = try columnSamples(layout.rows[range], edges: edges)
            for i in range {
                try Task.checkCancellation()
                let row = layout.rows[i]
                let height = i + 1 < range.upperBound ? layout.rows[i + 1].top - row.top : row.height
                text += """
                    <w:tr><w:trPr><w:cantSplit/><w:trHeight w:val="\(height)" w:hRule="exact"/></w:trPr>
                    """
                var column = 0
                // A lone title or total on a table row spans the grid. Leaving it
                // in the first column wraps the heading and shifts later amounts.
                if row.cells.count == 1, edges.count > 2 {
                    let cell = row.cells[0]
                    let paint = shading(cell, row: row, left: 0, right: layout.width, height: height,
                                        scale: layout.scale, shapes: shapes)
                    text += cellStart(edges, columns: 0..<(edges.count - 1),
                                      fill: paint.cell)
                    try paragraph(cell, height: row.height, left: 0, right: layout.width,
                                  scale: layout.scale, spanningTitle: true, runFill: paint.run)
                    text += "</w:tc></w:tr>"
                    guard text.utf8.count <= xmlLimit else { throw large }
                    continue
                }
                for cell in row.cells {
                    while column + 2 < edges.count, edges[column + 1] <= cell.left {
                        text += emptyCell(column, edges: edges, sample: samples[column], height: row.height, scale: layout.scale)
                        column += 1
                    }
                    let first = column
                    while column + 2 < edges.count, edges[column + 1] < cell.right { column += 1 }
                    let left = edges[first], right = edges[column + 1]
                    let paint = shading(cell, row: row, left: left, right: right, height: height,
                                        scale: layout.scale, shapes: shapes)
                    text += cellStart(edges, columns: first..<(column + 1), fill: paint.cell)
                    let leading = cell.paragraphHeight(in: row, scale: layout.scale)
                    try paragraph(cell, height: leading, left: left, right: right, scale: layout.scale,
                                  runFill: paint.run)
                    text += "</w:tc>"
                    column += 1
                }
                while column + 1 < edges.count {
                    text += emptyCell(column, edges: edges, sample: samples[column], height: row.height, scale: layout.scale)
                    column += 1
                }
                text += "</w:tr>"
                guard text.utf8.count <= xmlLimit else { throw large }
            }
            text += "</w:tbl>"
        }

        private func cellStart(_ edges: [Int], columns: Range<Int>, vertical: String? = nil,
                               fill: String? = nil, centered: Bool = false) -> String {
            let width = edges[columns.upperBound] - edges[columns.lowerBound]
            let merge = columns.count > 1 ? "<w:gridSpan w:val=\"\(columns.count)\"/>" : ""
            let continuation = vertical.map { "<w:vMerge w:val=\"\($0)\"/>" } ?? ""
            let shade = fill.map { "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\($0)\"/>" } ?? ""
            let alignment = centered ? #"<w:vAlign w:val="center"/>"# : ""
            return "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/>\(merge)\(continuation)\(shade)\(alignment)</w:tcPr>"
        }

        /// A Word table extends into the margins, and its row may include
        /// the blank gap to the next baseline. Shade a whole cell only when
        /// the source covers that *grid rectangle*, not merely its glyphs.
        /// Otherwise keep the original page-relative shape, backing just its
        /// label for readers that hide drawings behind a table.
        private func shading(_ cell: WordLayout.Cell, row: WordLayout.Row, left: Int, right: Int,
                             height: Int, scale: CGFloat, shapes: [WordShape]) -> (cell: String?, run: String?) {
            let unit = scale * 20
            guard unit > 0, !shapes.isEmpty else { return (nil, nil) }
            let grid = CGRect(x: CGFloat(left) / unit, y: CGFloat(row.top) / unit,
                              width: CGFloat(right - left) / unit, height: CGFloat(height) / unit)
            let label = CGRect(x: CGFloat(cell.left) / unit, y: grid.minY,
                               width: CGFloat(cell.right - cell.left) / unit, height: CGFloat(row.height) / unit)
            for shape in shapes.reversed() {
                guard let fill = shape.fill, shape.rect.height > 6 else { continue }
                // One twip for independently rounded edges.
                let band = shape.rect.insetBy(dx: -1 / unit, dy: -1 / unit)
                // Compare edges directly. On some Foundation versions
                // CGRect.contains rounds a recomputed intersection size.
                func covers(_ rect: CGRect) -> Bool {
                    rect.minX >= band.minX && rect.maxX <= band.maxX &&
                        rect.minY >= band.minY && rect.maxY <= band.maxY
                }
                if covers(grid) { return (String(format: "%06X", fill & 0xffffff), nil) }
                if covers(label), cell.runs.allSatisfy({ covers($0.rect) }) {
                    return (nil, String(format: "%06X", fill & 0xffffff))
                }
            }
            return (nil, nil)
        }

        private mutating func paragraph(
            _ cell: WordLayout.Cell, height: Int, left: Int, right: Int, scale: CGFloat, spanningTitle: Bool = false,
            runFill: String? = nil
        ) throws {
            // A lone amount in the right half of the page still needs right
            // alignment after bilingual rows split the label from the value.
            let amount = cell.endsInNumber && (left > 0 || cell.left * 2 > right)
            let label = cell.runs.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            let span = max(1, right - left)
            // A short column title that ends on the same edge as the amounts
            // below it stays right-aligned, so the header does not drift left.
            let header = left > 0 && !amount && !label.isEmpty && label.count <= 12
                && label.allSatisfy { !$0.isNumber }
                && cell.right * 2 > left + right
                && right - cell.right <= 3600
            // A wide centered title can have very little whitespace on either side.
            let title = spanningTitle && abs(cell.left - (right - cell.right)) <= span / 10
            let trailing = !title && (amount || header)
            // Large empty margins alone do not imply a centered heading.
            // A short label just after a logo must keep its source indent.
            // For ordinary paragraphs limit the resulting shift to 5 pt.
            let leadingGap = cell.left - left, trailingGap = right - cell.right
            let balanced = abs(leadingGap - trailingGap) <= min(200, span / 20)
            let centered = title || (!trailing && balanced && leadingGap > span / 5 && trailingGap > span / 5)
            let indent = trailing ? max(0, right - cell.right) : (centered ? 0 : max(0, cell.left - left))
            let alignment = trailing ? "right" : (centered ? "center" : "left")
            let indentation: String
            if title, abs(leadingGap - trailingGap) > 200 {
                // A heading may be centered *between* asymmetric columns.
                // Anchor its center without moving it to the page midpoint.
                let edge = leadingGap > trailingGap ? "left" : "right"
                indentation = "<w:ind w:\(edge)=\"\(abs(leadingGap - trailingGap))\"/>"
            } else {
                indentation = centered ? "" : "<w:ind w:\(alignment)=\"\(indent)\"/>"
            }
            // Word applies exact spacing to *each* line of a paragraph. Using
            // the full block height here repeated the leading at every break.
            let parts = cell.visualLines
            let shade = runFill.map { "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\($0)\"/>" } ?? ""
            let lineHeight = max(1, height / parts.count)
            text += paragraphStart(lineHeight, alignment: indentation + "<w:jc w:val=\"\(alignment)\"/>")
            for (index, part) in parts.enumerated() {
                if index > 0 { text += "<w:r><w:br/></w:r>" }
                let percent = try part.widthPercent(available: right - left - indent, height: lineHeight, scale: scale)
                let stretch = percent < 100 ? "<w:w w:val=\"\(percent)\"/>" : ""
                var previous: WordLine?
                for line in WordAmount.merge(part.runs) {
                    let halfPoints = cell.halfPoints(line, height: lineHeight, scale: scale)
                    let color = String(format: "%06X", line.color & 0xffffff)
                    let bold = line.bold ? "<w:b/>" : ""
                    let italic = line.italic ? "<w:i/>" : ""
                    text += """
                        <w:r><w:rPr><w:rFonts w:ascii="Helvetica Neue" w:hAnsi="Helvetica Neue" w:eastAsia="PingFang SC" w:cs="Helvetica Neue"/>\(bold)\(italic)<w:color w:val="\(color)"/>
                        \(stretch)<w:sz w:val="\(halfPoints)"/>\(shade)</w:rPr><w:t xml:space="preserve">
                        """
                    if let previous, line.rect.minX - previous.rect.maxX > line.fontSize * 0.12,
                        previous.text.last?.isWhitespace == false, line.text.first?.isWhitespace == false { text += " " }
                    try appendRunText(line.text)
                    text += "</w:t></w:r>"
                    previous = line
                }
            }
            text += "</w:p>"
        }

        mutating func append(jpeg: Data, points: CGSize) throws {
            try Task.checkCancellation()
            guard mixedSection == nil, text.isEmpty, jpeg.starts(with: [0xff, 0xd8]), jpeg.suffix(2).elementsEqual([0xff, 0xd9]),
                points.width.isFinite, points.height.isFinite, min(points.width, points.height) > 0,
                max(points.width, points.height) < 30000
            else { throw invalid }
            try archive.add("word/media/page\(count+1).jpg", jpeg)
            sizes.append(points)
            count += 1
        }

        /// Sections allow mixed portrait and landscape PDFs. Word limits paper size
        /// to 22 inches. Reserve a small amount of space below the inline image.
        private func imageBody() -> String {
            var body = ""
            for (index, size) in sizes.enumerated() {
                let number = index + 1
                let scale = min(1, 1580 / max(size.width, size.height))
                let w = max(1440, Int((size.width * scale * 20).rounded()))
                let h = max(1440, Int((size.height * scale * 20).rounded()))
                let fit = min(CGFloat(w - 20) / size.width, CGFloat(h - 140) / size.height)
                let cx = max(1, Int(size.width * fit * 635))
                let cy = max(1, Int(size.height * fit * 635))
                let orientation = w > h ? "landscape" : "portrait"
                let section = """
                    <w:sectPr><w:pgSz w:w="\(w)" w:h="\(h)" w:orient="\(orientation)"/>
                    <w:pgMar w:top="0" w:right="0" w:bottom="0" w:left="0" w:header="0" w:footer="0" w:gutter="0"/>
                    <w:vAlign w:val="center"/></w:sectPr>
                    """
                let last = number == sizes.count
                body += """
                    <w:p><w:pPr><w:spacing w:before="0" w:after="0"/><w:jc w:val="center"/>
                    <w:rPr><w:sz w:val="2"/></w:rPr>\(last ? "" : section)</w:pPr>
                    <w:r><w:rPr><w:sz w:val="2"/></w:rPr><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">
                    <wp:extent cx="\(cx)" cy="\(cy)"/><wp:docPr id="\(number)" name="Page \(number)" descr="PDF 第 \(number) 页"/>
                    <a:graphic><a:graphicData uri="\(drawing)/picture"><pic:pic>
                    <pic:nvPicPr><pic:cNvPr id="\(number)" name="page\(number).jpg"/><pic:cNvPicPr/></pic:nvPicPr>
                    <pic:blipFill><a:blip r:embed="rId\(number)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
                    <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm>
                    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>
                    </a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
                    """
                if last { body += section }
            }
            return body
        }

        fileprivate mutating func finish() throws -> Data {
            guard count > 0 else { throw invalid }
            guard hasEditableContent || !sizes.isEmpty || mixedSection != nil else {
                throw Failure("所选页面没有可识别的正文。可改选「整页图片」保留可见内容。")
            }
            let body =
                sizes.isEmpty
                ? text + (mixedSection.map { spacer(20) + $0 } ?? """
                    <w:sectPr><w:pgSz w:w="\(pageWidth)" w:h="15840"/>
                    <w:pgMar w:top="\(margin)" w:right="\(margin)" w:bottom="\(margin)" w:left="\(margin)" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>
                    """) : imageBody()
            let xml = """
                <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                <w:document \(namespaces) xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><w:body>
                \(body)</w:body></w:document>
                """
            guard xml.utf8.count <= xmlLimit else { throw large }
            var extraTypes = ""
            if usesLayoutFonts {
                try archive.add("word/fontTable.xml", layoutFonts)
                extraTypes += """
                    <Override PartName="/word/fontTable.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.fontTable+xml"/>
                    """
            }
            for index in 0..<footerCount {
                extraTypes += """
                    <Override PartName="/word/footer\(index + 1).xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>
                    """
            }
            try archive.add(
                "[Content_Types].xml",
                """
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
                <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
                <Default Extension="xml" ContentType="application/xml"/>
                <Default Extension="png" ContentType="image/png"/>
                <Default Extension="jpg" ContentType="image/jpeg"/>
                <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
                \(extraTypes)
                </Types>
                """)
            try archive.add(
                "_rels/.rels",
                """
                <Relationships xmlns="\(rels)"><Relationship Id="rId1" Type="\(office)/officeDocument" Target="word/document.xml"/></Relationships>
                """)
            if usesLayoutFonts || !sizes.isEmpty || graphicCount > 0 || footerCount > 0 {
                var links = "<Relationships xmlns=\"\(rels)\">"
                if usesLayoutFonts {
                    links += """
                        <Relationship Id="rFonts" Type="\(office)/fontTable" Target="fontTable.xml"/>
                        """
                }
                if !sizes.isEmpty || graphicCount > 0 {
                    for number in 1...(graphicCount > 0 ? graphicCount : count) where !footerGraphicIDs.contains(number) {
                        links += imageLink(number)
                    }
                }
                for index in 0..<footerCount {
                    links += """
                        <Relationship Id="\(footerID(index + 1))" Type="\(office)/footer" Target="footer\(index + 1).xml"/>
                        """
                }
                try archive.add("word/_rels/document.xml.rels", links + "</Relationships>")
            }
            let data = Data(xml.utf8)
            try archive.add("word/document.xml", data)
            try archive.finish()
            return data
        }
    }

    /// Write one editable Word table per input, in selection order.
    static func writeTables(_ tables: [ExtractedTable], to url: URL) throws {
        try write(to: url) { writer in
            guard !tables.isEmpty else { throw Failure("没有可以导出的表格。") }
            for table in tables { try writer.append(table: table) }
        }
    }

    static func write(to url: URL, build: (inout Writer) throws -> Void) throws {
        _ = try write(to: url, cumulative: WordQualityReport(), build: build)
    }

    /// Return counts only after the actual OOXML has passed readback. A
    /// batch carries counts across files without laying out each page again.
    static func write(to url: URL, cumulative: WordQualityReport,
                      build: (inout Writer) throws -> Void) throws -> WordQualityReport {
        try Task.checkCancellation()
        guard url.isFileURL, !FileManager.default.fileExists(atPath: url.path) else { throw invalid }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try Data().write(to: tmp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let handle = try FileHandle(forWritingTo: tmp)
        var writer = Writer(archive: OfficeArchive(file: handle), quality: cumulative)
        let expected: Data
        do {
            try build(&writer)
            expected = try writer.finish()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        try Task.checkCancellation()
        let bytes = try Data(contentsOf: tmp, options: .alwaysMapped)
        guard try OfficeText.archiveMember(bytes, name: "word/document.xml") == expected else { throw invalid }
        try FileManager.default.moveItem(at: tmp, to: url)
        return writer.quality
    }
}
