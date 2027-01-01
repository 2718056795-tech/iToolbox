import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Values-only reader for simple Excel data sheets. Read a fixed, checked
/// member set. Never resolve arbitrary targets, evaluate functions or use
/// cached formula results. A rejected worksheet rejects the entire batch.
final class WorkbookValues: NSObject, XMLParserDelegate {
    private enum Part: String {
        case types = "Types", workbook, links = "Relationships", strings = "sst", styles = "styleSheet", grid = "worksheet"
        var namespace: String {
            switch self {
            case .types: return "http://schemas.openxmlformats.org/package/2006/content-types"
            case .links: return "http://schemas.openxmlformats.org/package/2006/relationships"
            default: return "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
            }
        }
    }

    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    private static let invalid = SpreadsheetFiles.invalid
    private static let unsupported = SpreadsheetFiles.unsupported
    private static let large = SpreadsheetFiles.oversized
    private var part = Part.types
    private var path = [String]()
    private var failure: Error?
    private var typesOK = false
    private var mappings = [String: [String]]()
    private var sheetDataSeen = false
    private var hidesZeros = false
    private var declaredSize: (columns: Int, rows: Int)?
    private var cell: (row: Int, column: Int)?
    private var plainStyles = [Bool]()
    private var ordinaryFonts = [Bool]()
    private var insideFont = false
    private var baseStyleSeen = false
    private var sheets = [(name: String, id: String)]()
    private var links = [String: String]()
    private var shared = false
    private var styles = false
    private var strings = [String]()
    private var formats = [Int: String]()
    private var cellStyles = [Int]()
    private var rows = [[String]]()
    private var row = 0, column = 0
    private var value = "", type = "", style = 0
    private var fragment = ""
    private var inValue = false
    private var hasValue = false
    private var usedBytes = 0
    private var decodedBytes = 0

    static func read(_ data: Data, append: ([[String]], String?) throws -> Void) throws {
        let reader = WorkbookValues()
        func load(_ part: Part, _ path: String, max: Int = 1024 * 1024) throws {
            try Task.checkCancellation()
            let xml: Data
            do { xml = try OfficeText.archiveMember(data, name: path, limit: max) }
            catch { try Task.checkCancellation(); throw invalid }
            reader.decodedBytes += xml.count
            guard reader.decodedBytes <= 24 * 1024 * 1024 else { throw large }
            try reader.parse(part, bytes: xml)
        }
        try load(.types, "[Content_Types].xml")
        guard reader.typesOK else { throw invalid }
        try load(.workbook, "xl/workbook.xml")
        guard !reader.sheets.isEmpty, Set(reader.sheets.map(\.id)).count == reader.sheets.count
        else { throw invalid }
        try load(.links, "xl/_rels/workbook.xml.rels")
        if reader.shared { try load(.strings, "xl/sharedStrings.xml", max: 8 * 1024 * 1024) }
        if reader.styles { try load(.styles, "xl/styles.xml") }
        var seen = Set<String>()
        for sheet in reader.sheets {
            guard let path = reader.links[sheet.id], seen.insert(path).inserted else { throw invalid }
            reader.rows.removeAll()
            reader.row = 0
            reader.column = 0
            reader.sheetDataSeen = false
            reader.hidesZeros = false
            reader.declaredSize = nil
            reader.cell = nil
            try load(.grid, path, max: 12 * 1024 * 1024)
            guard reader.sheetDataSeen, reader.cell == nil, !reader.rows.isEmpty else {
                throw DocumentMarkdown.Failure("工作簿中存在空表，请去除空表后重试。")
            }
            // Empty trailing cells are often absent from sheetData. Treat a
            // bounded dimension as a lower bound, never a license to truncate.
            if let size = reader.declaredSize {
                if size.rows > reader.rows.count {
                    reader.rows += Array(repeating: [], count: size.rows - reader.rows.count)
                }
                if reader.rows[0].count < size.columns {
                    reader.rows[0] += Array(repeating: "", count: size.columns - reader.rows[0].count)
                }
            }
            try append(reader.rows, sheet.name)
        }
    }

    private func parse(_ part: Part, bytes: Data) throws {
        guard !bytes.contains(0), String(data: bytes, encoding: .utf8) != nil,
              bytes.range(of: Data("<!DOCTYPE".utf8)) == nil,
              bytes.range(of: Data("<!ENTITY".utf8)) == nil else { throw Self.invalid }
        self.part = part
        mappings.removeAll()
        let parser = XMLParser(data: bytes)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        let ok = parser.parse()
        try Task.checkCancellation()
        if let failure { throw failure }
        guard ok, parser.parserError == nil, path.isEmpty, !inValue else { throw Self.invalid }
    }

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        mappings[prefix, default: []].append(namespaceURI)
    }

    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
        _ = mappings[prefix]?.popLast()
    }

    private func relationshipID(_ attributes: [String: String]) -> String? {
        let ids = attributes.compactMap { (key, value) -> String? in
            let pair = key.split(separator: ":")
            guard pair.count == 2, pair[1] == "id",
                  mappings[String(pair[0])]?.last == String(Self.office.dropLast()) else { return nil }
            return value
        }
        return ids.count == 1 ? ids[0] : nil
    }

    private func fail(_ parser: XMLParser, _ error: Error) {
        if failure == nil { failure = error }
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI ns: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        do {
            try Task.checkCancellation()
            // Calc emits this optional calculation preference even when every
            // cell is plain text. Limit the exception to that exact leaf.
            let calcPreference = part == .workbook && name == "extCalcPr" &&
                ns == "http://schemas.libreoffice.org/" && path == ["workbook", "extLst", "ext"] &&
                a == ["stringRefSyntax": "ExcelA1"]
            guard (ns == part.namespace || calcPreference), path.last != "extCalcPr",
                  path.count < 48, !inValue, !path.isEmpty || name == part.rawValue
            else { throw Self.unsupported }
            let parent = path.last
            path.append(name)
            switch part {
            case .types:
                if name == "Override", a["PartName"] == "/xl/workbook.xml" {
                    guard a["ContentType"] == "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml",
                          !typesOK else { throw Self.unsupported }
                    typesOK = true
                }
            case .workbook:
                if name == "workbookView", (a["visibility"] ?? "visible") != "visible" {
                    throw Self.unsupported
                }
                if name == "sheet" {
                    guard path == ["workbook", "sheets", "sheet"], let label = a["name"], !label.isEmpty, label.utf16.count <= 31,
                          (a["state"] ?? "visible") == "visible",
                          let id = relationshipID(a), !id.isEmpty else { throw Self.unsupported }
                    guard sheets.count < SpreadsheetFiles.limit else { throw Self.large }
                    sheets.append((label, id))
                }
            case .links:
                if name == "Relationship" { try relationship(a) }
            case .strings:
                if name == "color" && path.contains("rPr") && !Self.plainColor(a) { throw Self.unsupported }
                if name == "si" {
                    guard parent == "sst", strings.count < 120_000 else { throw Self.large }
                    value = ""
                } else if name == "t" {
                    guard parent == "si" || (parent == "r" && path.dropLast(2).last == "si") else {
                        throw Self.unsupported
                    }
                    inValue = true
                }
            case .styles:
                // Be conservative with formatting which can conceal data.
                // A colored font or a fill may match its background exactly.
                if name == "font" && parent == "fonts" {
                    ordinaryFonts.append(true)
                    insideFont = true
                }
                if insideFont && name == "color" {
                    if !Self.plainColor(a) && !ordinaryFonts.isEmpty { ordinaryFonts[ordinaryFonts.count - 1] = false }
                }
                if name == "numFmt", parent == "numFmts" {
                    guard let id = Int(a["numFmtId"] ?? ""), let code = a["formatCode"],
                          code.utf8.count <= 256, formats.updateValue(code, forKey: id) == nil else { throw Self.invalid }
                }
                if name == "xf", parent == "cellXfs" || parent == "cellStyleXfs" {
                    guard let id = Int(a["numFmtId"] ?? "0"), let font = Int(a["fontId"] ?? "0"),
                          cellStyles.count < 4096 else { throw Self.invalid }
                    let ordinary = ordinaryFonts.indices.contains(font) && ordinaryFonts[font] &&
                        (a["fillId"] ?? "0") == "0" && (a["xfId"] ?? "0") == "0"
                    if parent == "cellXfs" {
                        cellStyles.append(id)
                        plainStyles.append(ordinary)
                    } else if plainStyles.isEmpty && cellStyles.isEmpty && !baseStyleSeen {
                        baseStyleSeen = true
                        guard ordinary && isGeneral(id) else { throw Self.unsupported }
                    }
                }
            case .grid:
                try beginCellPart(name, parent: parent, a)
            }
        } catch { fail(parser, error) }
    }

    private func relationship(_ a: [String: String]) throws {
        guard let id = a["Id"], let kind = a["Type"], let target = a["Target"],
              a["TargetMode"] == nil || a["TargetMode"] == "Internal" else { throw Self.unsupported }
        let key = target.hasPrefix("/xl/") ? String(target.dropFirst(4)) : target
        switch kind {
        case Self.office + "worksheet":
            guard key.range(of: #"^worksheets/sheet[1-9][0-9]{0,5}\.xml\z"#, options: .regularExpression) != nil,
                  links.updateValue("xl/" + key, forKey: id) == nil else { throw Self.invalid }
        case Self.office + "sharedStrings":
            guard key == "sharedStrings.xml", !shared else { throw Self.invalid }
            shared = true
        case Self.office + "styles":
            guard key == "styles.xml", !styles else { throw Self.invalid }
            styles = true
        case Self.office + "theme": break
        default: throw Self.unsupported
        }
    }

    private static func plainColor(_ a: [String: String]) -> Bool {
        (a["theme"] == "1" || a["auto"] == "1" || a["indexed"] == "64") && a.count == 1
    }

    private static func visibleExtent(_ text: String?) throws {
        guard let text else { return }
        guard let value = Double(text), value.isFinite, value > 0 else { throw Self.unsupported }
    }

    private static func coordinate(_ ref: String) throws -> (row: Int, column: Int) {
        guard ref.utf8.count <= 10 else { throw invalid }
        let letters = ref.utf8.prefix(while: { (65...90).contains($0) })
        guard (1...3).contains(letters.count), let r = Int(ref.dropFirst(letters.count)),
              String(ref.dropFirst(letters.count)) == String(r), r > 0 else { throw invalid }
        let c = letters.reduce(0) { $0 * 26 + Int($1) - 64 }
        guard c <= 64, r <= 500 else { throw large }
        return (r, c)
    }

    private func beginCellPart(_ name: String, parent: String?, _ a: [String: String]) throws {
        switch name {
        case "dimension":
            guard path == ["worksheet", "dimension"], declaredSize == nil, let ref = a["ref"], ref.utf8.count <= 24
            else { throw Self.invalid }
            let corners = ref.split(separator: ":", omittingEmptySubsequences: false)
            guard (1...2).contains(corners.count), let last = corners.last else { throw Self.invalid }
            let first = try Self.coordinate(String(corners[0]))
            let end = try Self.coordinate(String(last))
            guard first.column <= end.column && first.row <= end.row else { throw Self.invalid }
            declaredSize = (end.column, end.row)
        case "sheetData":
            guard path == ["worksheet", "sheetData"], !sheetDataSeen, cell == nil else { throw Self.invalid }
            sheetDataSeen = true
        case "sheetView":
            guard !sheetDataSeen else { throw Self.invalid }
            if ["0", "false"].contains(a["showZeros"] ?? "1") { hidesZeros = true }
        case "sheetFormatPr":
            guard ["0", "false"].contains(a["zeroHeight"] ?? "0") else { throw Self.unsupported }
            for key in ["defaultRowHeight", "defaultColWidth"] where a[key] != nil {
                try Self.visibleExtent(a[key])
            }
        case "col", "row":
            guard cell == nil, ["0", "false"].contains(a["hidden"] ?? "0"),
                  (a["style"] ?? "0") == "0", (a["s"] ?? "0") == "0" else { throw Self.unsupported }
            if name == "row" {
                guard path == ["worksheet", "sheetData", "row"], let n = Int(a["r"] ?? ""),
                      n > row, rows.count == row else { throw Self.invalid }
                guard n <= 500 else { throw Self.large }
                if a["ht"] == nil && !["0", "false"].contains(a["customHeight"] ?? "0") { throw Self.unsupported }
                try Self.visibleExtent(a["ht"])
                rows += Array(repeating: [], count: n - row)
                row = n
                column = 0
            } else {
                guard path == ["worksheet", "cols", "col"] else { throw Self.invalid }
                if a["width"] == nil && !["0", "false"].contains(a["customWidth"] ?? "0") { throw Self.unsupported }
                try Self.visibleExtent(a["width"])
            }
        case "c":
            guard path == ["worksheet", "sheetData", "row", "c"], cell == nil, row > 0, let ref = a["r"],
                  let id = Int(a["s"] ?? "0"), id >= 0 else { throw Self.invalid }
            let target = try Self.coordinate(ref)
            guard target.row == row, target.column > column, rows.indices.contains(row - 1),
                  rows[row - 1].count == column else { throw Self.invalid }
            rows[row - 1] += Array(repeating: "", count: target.column - column)
            column = target.column
            cell = (row - 1, column - 1)
            style = id
            type = a["t"] ?? "n"
            guard ["n", "s", "inlineStr", "b"].contains(type) else { throw Self.unsupported }
            value = ""
            hasValue = false
        case "is":
            guard parent == "c", cell != nil, type == "inlineStr", !hasValue else { throw Self.invalid }
        case "v":
            guard cell != nil, parent == "c", type != "inlineStr", !hasValue else { throw Self.invalid }
            inValue = true
            hasValue = true
        case "t":
            guard type == "inlineStr", parent == "is" || (parent == "r" && path.dropLast(2).last == "is")
            else { throw Self.unsupported }
            inValue = true
            hasValue = true
        case "color" where path.contains("rPr") && !Self.plainColor(a): throw Self.unsupported
        case "f", "mergeCells", "autoFilter", "sheetProtection", "drawing", "tableParts", "hyperlinks",
             "conditionalFormatting", "dataValidations", "legacyDrawing", "oleObjects": throw Self.unsupported
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inValue else { return }
        if value.utf8.count + fragment.utf8.count + string.utf8.count > 131072 { fail(parser, Self.large); return }
        fragment += string
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { fail(parser, Self.invalid); return }
        self.parser(parser, foundCharacters: text)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard failure == nil else { return }
        do {
            guard path.popLast() == name else { throw Self.invalid }
            if inValue && (name == "t" || name == "v") {
                // Escapes belong to each <t>. Two rich-text runs can spell a
                // literal escape sequence only after their text is joined.
                if name == "t" { value += try Self.unescaped(fragment) }
                else { value = fragment }
                fragment = ""
                inValue = false
            }
            if part == .strings && name == "si" { strings.append(value) }
            if part == .styles && name == "font" { insideFont = false }
            if part == .grid && name == "c" {
                guard let active = cell, active.row == row - 1, active.column == column - 1,
                      rows.indices.contains(active.row), rows[active.row].indices.contains(active.column)
                else { throw Self.invalid }
                let text = try cellText()
                usedBytes += text.utf8.count
                guard usedBytes <= SpreadsheetFiles.byteLimit else { throw Self.large }
                rows[active.row][active.column] = text
                cell = nil
            }
        } catch { fail(parser, error) }
    }

    // A standards-conforming writer may assign an explicit custom number
    // format to General. No sections, conditions or alternate masks here.
    private func isGeneral(_ id: Int) -> Bool {
        if id == 0 { return formats[0] == nil }
        return id >= 164 && formats[id] == "General"
    }

    private func cellText() throws -> String {
        guard hasValue && !value.isEmpty else {
            if type == "s" { throw Self.invalid }
            return ""
        }
        // Empty custom sections (including ;;;) can hide text too.
        // Apply the style check before resolving any value, including shared strings.
        if styles || style != 0 {
            guard cellStyles.indices.contains(style), plainStyles.indices.contains(style),
                  plainStyles[style] else { throw Self.unsupported }
            let code = cellStyles[style]
            if let custom = formats[code] {
                guard isGeneral(code) || custom.range(of: #"^(?:#,##)?0(?:\.0{1,14})?\z"#, options: .regularExpression) != nil
                else { throw Self.unsupported }
            } else if !(0...4).contains(code) && code != 49 { throw Self.unsupported }
        }
        switch type {
        case "inlineStr": return value
        case "s":
            guard let index = Int(value), strings.indices.contains(index) else { throw Self.invalid }
            return strings[index]
        case "b":
            guard value == "1" || value == "0" else { throw Self.invalid }
            return value == "1" ? "TRUE" : "FALSE"
        default:
            guard value.utf8.count <= 128,
                  value.range(of: #"^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\z"#,
                              options: .regularExpression) != nil else { throw Self.invalid }
            if hidesZeros, value.prefix(while: { $0 != "e" && $0 != "E" }).allSatisfy({ "0.+-".contains($0) }) {
                throw Self.unsupported
            }
            return value
        }
    }

    private static func unescaped(_ value: String) throws -> String {
        guard value.contains("_") else { return value }
        let pattern = try NSRegularExpression(pattern: #"_[xX]([a-fA-F0-9]{4})_"#)
        let source = value as NSString
        let matches = pattern.matches(in: value, range: NSRange(location: 0, length: source.length))
        var bytes = [UInt16]()
        var start = 0
        for match in matches {
            let range = NSRange(location: start, length: match.range.location - start)
            bytes += source.substring(with: range).utf16
            guard let code = UInt16(source.substring(with: match.range(at: 1)), radix: 16), code != 0 else {
                throw Self.invalid
            }
            bytes.append(code)
            start = NSMaxRange(match.range)
        }
        bytes += source.substring(from: start).utf16
        let decoded = String(decoding: bytes, as: UTF16.self)
        guard decoded.utf16.elementsEqual(bytes) else { throw Self.invalid }
        return decoded
    }
}
