import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Read back the fixed rows, sections and page-relative artwork written by
/// WordDocument. This intentionally isn't a renderer for arbitrary Office files.
/// All geometry below is in points, with a top-left origin.
struct WordProof {
    struct Run {
        var text = ""
        var size: CGFloat = 12
        var width: CGFloat = 1
        var bold = false, italic = false
        var color = 0
        var shade: Int?
    }
    struct Line {
        var runs = [Run]()
        var y: CGFloat = 0, height: CGFloat = 0
        var left: CGFloat = 0, right: CGFloat = 0
        var column: CGFloat = 0, width: CGFloat?
        var alignment = "left"
    }
    struct Drawing {
        var frame = CGRect.zero
        var part: String?
        var fill: Int?, stroke: Int?
        var weight: CGFloat = 0
    }
    struct Page {
        var size = CGSize.zero
        var drawings = [Drawing]()
        var lines = [Line]()
        var footer: String?
        var bottom: CGFloat = 0
    }

    let pages: [Page]
    private let bytes: Data

    init(_ bytes: Data) throws {
        self.bytes = bytes
        let body = Reader()
        try body.read(bytes, part: "document.xml")
        guard !body.pages.isEmpty, body.pages.count <= 500,
              body.page.drawings.isEmpty, body.page.lines.isEmpty else { throw WordDocument.invalid }
        var parts = body.pages
        for i in parts.indices {
            try Task.checkCancellation()
            guard let part = parts[i].footer else { continue }
            let footer = Reader()
            try footer.read(bytes, part: part)
            guard footer.pages.isEmpty else { throw WordDocument.invalid }
            let offset = parts[i].size.height - parts[i].bottom - footer.y
            for var line in footer.page.lines {
                line.y += offset
                parts[i].lines.append(line)
            }
            parts[i].drawings.append(contentsOf: footer.page.drawings)
        }
        pages = parts
    }

    func picture(_ path: String) throws -> Data {
        try OfficeText.archiveMember(bytes, name: "word/" + path, limit: 32 * 1024 * 1024)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var pages = [Page]()
        var page = Page()
        var y: CGFloat = 0
        private var cell: CGFloat = 0, row: CGFloat = 0, column: CGFloat = 0
        private var cellStart = 0
        private var verticalMerge: String?
        private var centered = false
        private var centeredAmount: (index: Int, column: CGFloat, top: CGFloat)?
        private var line = Line(), run = Run(), drawing = Drawing()
        private var insideRow = false, inRun = false, inDrawing = false, outline = false
        private var paragraph = false, horizontal = false
        private var tabs = [CGFloat](), tabIndex = 0
        private var content = "", collecting = false
        private var links = [String: String]()
        private var valid = true
        private var depth = 0

        func read(_ data: Data, part: String) throws {
            if let rels = try? OfficeText.archiveMember(data, name: "word/_rels/" + part + ".rels") {
                try parse(rels)
            }
            let content = try OfficeText.archiveMember(data, name: "word/" + part)
            if part == "document.xml" {
                // Reject foreign producers and non-page layouts. Their own
                // styles, alternate content and hidden runs require Quick Look.
                let header = String(decoding: content.prefix(1000), as: UTF8.self)
                guard header.contains(#"xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><w:body>"#)
                else { throw WordDocument.invalid }
            }
            try parse(content)
        }

        private func parse(_ data: Data) throws {
            try Task.checkCancellation()
            guard let xml = String(data: data, encoding: .utf8),
                  !xml.contains("<!"), !xml.contains("\0") else { throw WordDocument.invalid }
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.delegate = self
            let success = parser.parse()
            try Task.checkCancellation()
            guard success, valid, depth == 0, parser.parserError == nil else { throw WordDocument.invalid }
        }

        private func finishLine() {
            if !line.runs.isEmpty { page.lines.append(line) }
            line.runs = []
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String] = [:]) {
            depth += 1
            guard valid, depth < 48, !Task.isCancelled else { parser.abortParsing(); return }
            func value(_ key: String = "w:val", _ unit: CGFloat = 20) -> CGFloat {
                guard let raw = a[key], let n = Int(raw), (-100_000_000...100_000_000).contains(n) else {
                    valid = false
                    return 0
                }
                return CGFloat(n) / unit
            }
            switch name {
            case "Relationship":
                guard let id = a["Id"], let target = a["Target"], a["TargetMode"] == nil,
                      links[id] == nil, target.count < 70, !target.contains("..") else { valid = false; return }
                links[id] = target
            case "w:pgSz": page.size = CGSize(width: value("w:w"), height: value("w:h"))
            case "w:pgMar":
                guard a["w:left"] == "0", a["w:right"] == "0", a["w:top"] == "0" else {
                    valid = false; return
                }
                page.bottom = value("w:footer")
            case "w:footerReference":
                guard let id = a["r:id"], let part = links[id], part.hasPrefix("footer"),
                      part.hasSuffix(".xml"), !part.contains("/") else { valid = false; return }
                page.footer = part
            case "wp:inline": valid = false
            case "wp:anchor": drawing = Drawing(); inDrawing = true
            case "wp:positionH", "wp:positionV":
                horizontal = name == "wp:positionH"
                if a["relativeFrom"] != "page" { valid = false }
            case "wp:posOffset", "w:t": content = ""; collecting = true
            case "wp:extent":
                drawing.frame.size = CGSize(width: value("cx", 12700), height: value("cy", 12700))
            case "a:blip":
                guard let id = a["r:embed"], let path = links[id],
                      path.hasPrefix("media/image"), path.hasSuffix(".png") else { valid = false; return }
                drawing.part = path
            case "a:ln": outline = true; if a["w"] != nil { drawing.weight = value("w", 12700) }
            case "a:srgbClr":
                if outline { drawing.stroke = Int(a["val"] ?? "", radix: 16) }
                else { drawing.fill = Int(a["val"] ?? "", radix: 16) }
            case "w:tr": insideRow = true; column = 0; row = 0
            case "w:trHeight": row = value()
            case "w:tc":
                cellStart = page.lines.count
                verticalMerge = nil
                centered = false
            case "w:tcW": cell = value("w:w")
            case "w:vMerge": verticalMerge = a["w:val"] ?? "continue"
            case "w:vAlign": centered = a["w:val"] == "center"
            case "w:p":
                paragraph = true
                line = Line(y: y, column: column, width: insideRow ? cell : nil)
                tabs = []; tabIndex = 0
            case "w:spacing":
                if a["w:lineRule"] != "exact" { valid = false; return }
                line.height = value("w:line")
            case "w:ind":
                if a["w:left"] != nil { line.left = value("w:left") }
                if a["w:right"] != nil { line.right = value("w:right") }
            case "w:jc": line.alignment = a["w:val"] ?? "left"
            case "w:r": run = Run(); inRun = true
            case "w:b": run.bold = true
            case "w:i": run.italic = true
            case "w:color": run.color = Int(a["w:val"] ?? "", radix: 16) ?? 0
            case "w:shd":
                let color = Int(a["w:fill"] ?? "", radix: 16)
                if inRun { run.shade = color }
                else if insideRow, let color {
                    page.drawings.append(Drawing(frame: CGRect(x: column, y: y, width: cell, height: row), fill: color))
                }
            case "w:sz": if inRun { run.size = value("w:val", 2) }
            case "w:w": if inRun { run.width = value("w:val", 100) }
            case "w:br": finishLine(); line.y += line.height
            case "w:tab":
                if !inRun { tabs.append(value("w:pos")) }
                else if tabIndex < tabs.count {
                    finishLine()
                    line.left = tabs[tabIndex]
                    tabIndex += 1
                } else { run.text += "    " }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if collecting { content += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            depth -= 1
            switch name {
            case "wp:posOffset":
                collecting = false
                guard let n = Int(content), (-100_000_000...100_000_000).contains(n) else { valid = false; return }
                if horizontal { drawing.frame.origin.x = CGFloat(n) / 12700 }
                else { drawing.frame.origin.y = CGFloat(n) / 12700 }
            case "a:ln": outline = false
            case "wp:anchor":
                guard inDrawing, drawing.frame.width > 0, drawing.frame.height > 0 else { valid = false; return }
                inDrawing = false
                page.drawings.append(drawing)
            case "w:t":
                collecting = false
                guard inRun, paragraph, run.size > 0, run.size <= 819, run.width > 0, run.width <= 6 else {
                    valid = false; return
                }
                run.text += content
                if !run.text.isEmpty { line.runs.append(run) }
                run.text = ""
            case "w:r": inRun = false
            case "w:p":
                finishLine()
                if !insideRow && paragraph { y = line.y + line.height }
                paragraph = false
            case "w:tc":
                // appendStacked writes one amount across two fixed rows. Only
                // the continuation tells us the bottom of the merged cell.
                if centered, verticalMerge == "restart", page.lines.count == cellStart + 1 {
                    centeredAmount = (cellStart, column, y)
                } else if verticalMerge == "continue", let amount = centeredAmount,
                          amount.column == column, page.lines.indices.contains(amount.index) {
                    let spare = y + row - amount.top - page.lines[amount.index].height
                    page.lines[amount.index].y = amount.top + max(0, spare / 2)
                    centeredAmount = nil
                }
                column += cell
            case "w:tbl": centeredAmount = nil
            case "w:tr": y += row; column = 0; insideRow = false
            case "w:sectPr":
                guard (1...1584).contains(page.size.width), (1...1584).contains(page.size.height),
                      pages.count < 500 else { valid = false; return }
                pages.append(page)
                page = Page(); y = 0; paragraph = false
            default: break
            }
        }
    }
}
