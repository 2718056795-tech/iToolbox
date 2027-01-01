import Foundation

/// Write an offline Office Open XML workbook. Never emit formulas, hyperlinks
/// or external relationships, including when a cell starts with "=".
enum ExcelWorkbook {
    private static let spreadsheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let relations = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let content = "application/vnd.openxmlformats-officedocument.spreadsheetml"
    private static let tooLarge = Failure("工作簿过大，请分批选择表格或逐张导出 CSV。")

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// Only publish a complete workbook. Each sheet is written before rendering
    /// the next one, so a multi-page PDF never needs a whole second copy in RAM.
    static func write(_ tables: [ExtractedTable], into directory: URL,
                      calculateFormattedNumbers: Bool = false, textColumns: Set<Int> = []) throws -> URL {
        try Task.checkCancellation()
        guard let first = tables.first else { throw Failure("没有可以导出的表格。") }
        guard tables.count <= 4090 else { throw tooLarge }
        let name = tables.count == 1 ? "第\(first.page)页-表\(first.number)" : "提取表格-\(tables.count)张"
        let url = directory.appendingPathComponent(name + ".xlsx")
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw Failure("已存在同名工作簿。请另选文件夹或更换名称。")
        }
        let pending = directory.appendingPathComponent(UUID().uuidString)
        // Apply protection before the first page or row is staged, including
        // incomplete and cancelled exports. A rename keeps the file attributes.
        #if os(iOS)
        try Data().write(to: pending, options: [.withoutOverwriting, .completeFileProtection])
        #else
        try Data().write(to: pending, options: .withoutOverwriting)
        #endif
        defer { try? FileManager.default.removeItem(at: pending) }
        let file = try FileHandle(forWritingTo: pending)
        do {
            var zip = OfficeArchive(file: file)
            try zip.add("_rels/.rels", """
            <Relationships xmlns="\(relations)"><Relationship Id="rId1" Type="\(office)/officeDocument" Target="xl/workbook.xml"/></Relationships>
            """)
            var styles = ExtraNumberStyles(extended: calculateFormattedNumbers)
            var types = """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Override PartName="/xl/workbook.xml" ContentType="\(content).sheet.main+xml"/>
            <Override PartName="/xl/styles.xml" ContentType="\(content).styles+xml"/>
            """
            var links = """
            <Relationships xmlns="\(relations)"><Relationship Id="style" Type="\(office)/styles" Target="styles.xml"/>
            """
            var book = """
            <workbook xmlns="\(spreadsheet)" xmlns:r="\(office)"><sheets>
            """
            var titles = Set<String>()
            for (offset, table) in tables.enumerated() {
                try Task.checkCancellation()
                let index = offset + 1
                let path = "worksheets/sheet\(index).xml"
                let proposed = "第\(table.page)页-表\(table.number)"
                let title = proposed.count <= 31 && titles.insert(proposed).inserted ? proposed : "工作表\(index)"
                book += "<sheet name=\"\(title)\" sheetId=\"\(index)\" r:id=\"rId\(index)\"/>"
                links += "<Relationship Id=\"rId\(index)\" Type=\"\(office)/worksheet\" Target=\"\(path)\"/>"
                types += "<Override PartName=\"/xl/\(path)\" ContentType=\"\(content).worksheet+xml\"/>"
                try zip.add("xl/" + path, try worksheet(table, calculateFormattedNumbers: calculateFormattedNumbers,
                                                      textColumns: textColumns, styles: &styles))
            }
            try zip.add("xl/styles.xml", numberStyles(styles))
            try zip.add("xl/workbook.xml", book + "</sheets></workbook>")
            try zip.add("xl/_rels/workbook.xml.rels", links + "</Relationships>")
            try zip.add("[Content_Types].xml", types + "</Types>")
            try zip.finish()
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: pending, to: url)
        return url
    }

    /// Preserve the original decimal precision when the workbook is opened.
    private static func numberStyles(_ extra: ExtraNumberStyles) -> String {
        var formats = ""
        var cells = "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
        // Style 0 is General. Each family has 15 possible decimal precisions.
        let baseCount = extra.start
        let count = baseCount + extra.codes.count
        for index in 1..<count {
            let format: String
            if index < baseCount {
                let places = index % 15
                let suffix = index < 15 ? "" : index < 30 ? "%" : "E+00"
                let fraction = places == 0 ? "" : "." + String(repeating: "0", count: places)
                format = "0" + fraction + suffix
            } else {
                format = extra.codes[index - baseCount]
            }
            formats += "<numFmt numFmtId=\"\(163 + index)\" formatCode=\"\(format)\"/>"
            cells += "<xf numFmtId=\"\(163 + index)\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/>"
        }
        return """
        <styleSheet xmlns="\(spreadsheet)">
        <numFmts count="\(count - 1)">\(formats)</numFmts>
        <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
        <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
        <borders count="1"><border/></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="\(count)">\(cells)</cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """
    }

    /// One style table for the workbook. Format codes come only from a
    /// bounded grammar. Never interpolate OCR text as an Excel format.
    private struct ExtraNumberStyles {
        let start: Int
        private(set) var codes = [String]()
        private var indexes = [String: Int]()

        init(extended: Bool) {
            start = extended ? 45 : 15
        }

        private mutating func index(for code: String) -> Int {
            if let existing = indexes[code] { return existing }
            let id = start + codes.count
            indexes[code] = id
            codes.append(code)
            return id
        }

        mutating func style(for number: TableNumber, source: String) -> Int {
            // TableNumber has already validated every group and decimal.
            // Keep the value numeric and let Excel localize the separator.
            guard source.contains(",") else { return number.places }
            return index(for: "#,##0." + String(repeating: "0", count: number.places))
        }

        // Only on opt-in. Quote the currency symbol and preserve its sign
        // position. No currency conversion or rates are involved.
        mutating func currency(_ text: String) -> (style: Int, value: String)? {
            guard text.utf8.count <= TableNumber.byteLimit + 4 else { return nil }
            var body = text[...]
            let signs = "-−－﹣"
            let leadingMinus = body.first.map { signs.contains($0) } == true
            if leadingMinus { body.removeFirst() }
            guard let symbol = body.first, "¥￥$€£₩₹₽₺₫฿₱".contains(symbol) else { return nil }
            body.removeFirst()
            let space = body.first == " "
            if space { body.removeFirst() }
            let innerMinus = body.first.map { signs.contains($0) } == true
            if innerMinus {
                guard !leadingMinus else { return nil }
                body.removeFirst()
            }
            // Two decimal places disambiguate comma grouping from a decimal
            // separator. TableNumber also protects IDs and Excel's digit limit.
            guard body.utf8.first.map({ (48...57).contains($0) }) == true,
                  let amount = TableNumber(String(body)), amount.places == 2 else { return nil }
            let negative = leadingMinus || innerMinus
            guard !negative || amount.canonical != "0.00" else { return nil }
            let prefix = "&quot;" + String(symbol) + (space ? " " : "") + "&quot;"
            let digits = body.contains(",") ? "#,##0.00" : "0.00"
            let positive = prefix + digits
            let minus = innerMinus ? prefix + "-" + digits : "-" + positive
            // At most 12 symbols × 2 spaces × 2 groupings × 2 sign positions.
            return (index(for: positive + ";" + minus), (negative ? "-" : "") + amount.canonical)
        }
    }

    /// Optional numeric cells. Leave the original text intact on ambiguous
    /// input. Write decimal strings directly instead of rounding via Double.
    private static func rateOrExponent(_ text: String) -> (style: Int, value: String)? {
        guard text.utf8.count <= 32, !text.contains(",") else { return nil }
        if text.last == "%" || text.last == "％" {
            guard let number = TableNumber(String(text.dropLast())) else { return nil }
            return (15 + number.places, number.canonical + "E-2")
        }
        let parts = text.split(omittingEmptySubsequences: false) { $0 == "E" || $0 == "e" }
        guard parts.count == 2, let mantissa = TableNumber(String(parts[0])),
              let first = parts[1].first else { return nil }
        let digits = mantissa.canonical.drop(while: { $0 == "-" })
        let minus = "-−－﹣".contains(first)
        let explicitSign = minus || first == "+"
        let power = parts[1].dropFirst(explicitSign ? 1 : 0)
        // Require normalized scientific notation. A code such as 1E12 or
        // 03E-8 must not turn into a quantity. Exclude Excel under/overflow.
        guard digits.first != "0", digits.count == 1 || digits.dropFirst().first == ".",
              explicitSign || mantissa.places > 0,
              (1...3).contains(power.utf8.count), power.utf8.allSatisfy({ (48...57).contains($0) }),
              let exponent = Int(power), exponent <= 307 else { return nil }
        return (30 + mantissa.places, mantissa.canonical + (minus ? "E-" : "E+") + String(exponent))
    }

    private static func column(_ index: Int) -> String {
        var n = index + 1
        var result = ""
        while n > 0 {
            n -= 1
            result = String(UnicodeScalar(UInt8(65 + n % 26))) + result
            n /= 26
        }
        return result
    }

    private static func worksheet(_ table: ExtractedTable, calculateFormattedNumbers: Bool,
                                  textColumns: Set<Int>, styles: inout ExtraNumberStyles) throws -> String {
        guard table.conflictingMerges.isEmpty else {
            throw Failure("\(table.title) 的合并范围冲突，请先核对原图并取消冲突的合并。")
        }
        let width = table.width
        guard (1...64).contains(width), (1...500).contains(table.rows.count),
              table.rows.allSatisfy({ $0.count == width }) else { throw tooLarge }
        let columns = (0..<width).map(column)
        var widths = Array(repeating: 12, count: width)
        var data = ""
        for (r, row) in table.rows.enumerated() {
            try Task.checkCancellation()
            data += "<row r=\"\(r + 1)\">"
            for (c, value) in row.enumerated() where !value.isEmpty {
                let ref = columns[c] + String(r + 1)
                guard value.utf16.count <= 32_767 else {
                    throw Failure("\(table.title) 的 \(ref) 超过 Excel 的字符上限，请缩短内容或改用 CSV。")
                }
                let length = value.unicodeScalars.prefix(40).reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
                widths[c] = max(widths[c], min(42, length + 2))
                if !textColumns.contains(c), let number = TableNumber(value) {
                    let style = styles.style(for: number, source: value)
                    data += "<c r=\"\(ref)\" s=\"\(style)\" t=\"n\"><v>\(number.canonical)</v></c>"
                } else if !textColumns.contains(c), calculateFormattedNumbers,
                          let number = styles.currency(value) ?? rateOrExponent(value) {
                    widths[c] = max(widths[c], 4 + number.value.utf8.count)
                    data += "<c r=\"\(ref)\" s=\"\(number.style)\" t=\"n\"><v>\(number.value)</v></c>"
                } else {
                    data += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escaped(value))</t></is></c>"
                }
                guard data.utf8.count <= 16 * 1024 * 1024 else { throw tooLarge }
            }
            data += "</row>"
        }
        var cols = ""
        for (c, size) in widths.enumerated() {
            cols += "<col min=\"\(c + 1)\" max=\"\(c + 1)\" width=\"\(size)\" customWidth=\"1\"/>"
        }
        var spans = [String]()
        var occupied = Array(repeating: false, count: table.rows.count * width)
        for cell in table.merged {
            try Task.checkCancellation()
            let r = cell.rows, c = cell.columns
            guard r.lowerBound >= 0, c.lowerBound >= 0, r.upperBound < table.rows.count, c.upperBound < width,
                  r.count > 1 || c.count > 1 else { continue }
            // Excel repairs overlapping or repeated spans by discarding
            // merges. Keep every edited value and emit only valid regions.
            guard r.allSatisfy({ i in c.allSatisfy { j in
                !occupied[i * width + j] && ((i == r.lowerBound && j == c.lowerBound) || table.rows[i][j].isEmpty)
            } }) else { continue }
            for i in r { for j in c { occupied[i * width + j] = true } }
            spans.append("<mergeCell ref=\"\(columns[c.lowerBound])\(r.lowerBound+1):\(columns[c.upperBound])\(r.upperBound+1)\"/>")
        }
        let merges = spans.isEmpty ? "" : "<mergeCells count=\"\(spans.count)\">\(spans.joined())</mergeCells>"
        // The worksheet width is in default-font digits, not points. A4
        // portrait fits roughly 90 digits after margins and font variation.
        // Keep ordinary ledgers together, without reducing 64 columns to a
        // single unreadable strip or scaling 500 rows to one page vertically.
        let printWidth = widths.reduce(0, +)
        let orientation = printWidth > 90 ? "landscape" : "portrait"
        let digitsPerPage = 160
        let pagesAcross = (printWidth + digitsPerPage - 1) / digitsPerPage
        return """
        <worksheet xmlns="\(spreadsheet)">
        <sheetPr><tabColor rgb="FF29966F"/><pageSetUpPr fitToPage="1"/></sheetPr>
        <dimension ref="A1:\(columns[width-1])\(table.rows.count)"/>
        <cols>\(cols)</cols><sheetData>\(data)</sheetData>\(merges)
        <pageMargins left="0.39" right="0.39" top="0.5" bottom="0.5" header="0.2" footer="0.2"/>
        <pageSetup paperSize="9" fitToWidth="\(pagesAcross)" fitToHeight="0" orientation="\(orientation)"/>
        </worksheet>
        """
    }

    private static func escaped(_ input: String) -> String {
        // Protect literal OOXML escape sequences before encoding control bytes.
        let value = input.contains("_") ? input.replacingOccurrences(
            of: "_(?=[xX][a-fA-F0-9]{4}_)", with: "_x005F_", options: .regularExpression
        ) : input
        var text = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "&": text += "&amp;"
            case "<": text += "&lt;"
            case ">": text += "&gt;"
            case "\r": text += "&#13;"
            case "\n", "\t": text.unicodeScalars.append(scalar)
            default:
                if scalar.value < 32 || scalar.value == 0xfffe || scalar.value == 0xffff {
                    text += String(format: "_x%04X_", scalar.value)
                } else {
                    text.unicodeScalars.append(scalar)
                }
            }
        }
        return text
    }
}
