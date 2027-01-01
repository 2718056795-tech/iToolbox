import CoreFoundation
import Foundation
#if os(Linux)
import Glibc
#endif
#if canImport(PDFKit)
import PDFKit
#endif

enum DocumentMarkdown {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static let outputLimit = 2 * 1024 * 1024
    static let tooLarge = Failure("转换后的 Markdown 超过 2 MB，请先拆分文档。")

    struct Writer {
        private(set) var text = ""
        mutating func append(_ value: String) throws {
            try Task.checkCancellation()
            guard value.utf8.count <= outputLimit - text.utf8.count else { throw tooLarge }
            text += value
        }
    }

    static func convert(_ url: URL, title: String, progress: Progress? = nil) throws -> String {
        try Task.checkCancellation()
        let ext = url.pathExtension.lowercased()
        let megabytes: Int
        switch ext {
        case "pdf": megabytes = 128
        case "docx": megabytes = 32
        case "txt", "md", "markdown", "json", "tsv", "csv": megabytes = 4
        default: throw Failure("请选择 PDF、DOCX、TXT、Markdown、JSON、CSV 或 TSV 文件。")
        }
        guard url.isFileURL else { throw Failure("无法读取本地文件。") }
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let info = try? fresh.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize
        else { throw Failure("无法读取本地文件。") }
        guard size <= megabytes * 1024 * 1024 else {
            throw Failure("此类文件最多支持 \(megabytes) MB，请先拆分文件。")
        }
        let name = title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        var writer = Writer()
        if ext != "md" && ext != "markdown" && !name.isEmpty {
            try writer.append("# \(escape(name))\n\n")
        }
        if ext == "pdf" {
            try pdf(url, into: &writer, progress: progress)
        } else {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count == size else {
                throw Failure("读取文件失败，请重新选择文件。")
            }
            if ext == "docx" {
                try OfficeText.convert(data, into: &writer)
            } else {
                let source = try decode(data, allowWindowsChinese: ["txt", "csv", "tsv"].contains(ext))
                switch ext {
                case "md", "markdown":
                    // Preserve YAML front matter, headings and the author's existing formatting.
                    try writer.append(source)
                case "csv", "tsv":
                    let table = try parse(source, delimiter: ext == "csv" ? 44 : 9)
                    try table.write(into: &writer)
                case "json":
                    guard (try? JSONSerialization.jsonObject(with: Data(source.utf8), options: .fragmentsAllowed)) != nil else {
                        throw Failure("JSON 格式不正确，请检查引号、括号和逗号。")
                    }
                    // Keep the original keys, number precision and whitespace.
                    try writer.append("```json\n\(source)\n```\n")
                default:
                    try writer.append(escape(source))
                }
            }
        }
        try Task.checkCancellation()
        return writer.text
    }

    private static func decode(_ data: Data, allowWindowsChinese: Bool, tableLimit: Int? = nil) throws -> String {
        let encoding: String.Encoding
        let skip: Int
        if data.starts(with: [0xFF, 0xFE]) { encoding = .utf16LittleEndian; skip = 2 }
        else if data.starts(with: [0xFE, 0xFF]) { encoding = .utf16BigEndian; skip = 2 }
        else { encoding = .utf8; skip = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0 }
        let payload = data.dropFirst(skip)
        guard encoding == .utf8 || payload.count.isMultiple(of: 2) else { throw Failure("UTF-16 文本不完整，请重新导出。") }
        var decoded = String(data: payload, encoding: encoding)
        // An explicit BOM is authoritative. Never reinterpret broken Unicode as another encoding.
        if decoded == nil && skip == 0 && allowWindowsChinese {
            try Task.checkCancellation()
            decoded = windowsChinese(data)
        }
        guard let text = decoded, !text.utf8.contains(0) else {
            throw Failure(allowWindowsChinese
                          ? "无法识别文本。请使用 UTF-8、带 BOM 的 UTF-16 或 GB18030／GBK 中文文本。"
                          : "请使用 UTF-8 或带 BOM 的 UTF-16 文本文件。")
        }
        guard text.utf8.count <= (tableLimit ?? outputLimit) else {
            if tableLimit != nil { throw Failure("解码后的表格超过 8 MB，请先拆分。") }
            throw tooLarge
        }
        guard text.contains(where: { !$0.isWhitespace }) else { throw Failure("文件中没有可转换的文字。") }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func windowsChinese(_ data: Data) -> String? {
        // GB18030 includes GBK. Reject binary-looking input and any lossy or ambiguous mapping.
        guard let decoded = decodeWindowsChinese(data),
              decoded.text.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else { return nil }
        for scalar in decoded.text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" { continue }
            if scalar == "\u{FFFD}" { return nil }
            switch scalar.properties.generalCategory {
            case .control, .privateUse, .unassigned: return nil
            default: break
            }
        }
        guard decoded.roundtrip == data else { return nil }
        return decoded.text
    }

    private static func decodeWindowsChinese(_ data: Data) -> (text: String, roundtrip: Data)? {
        let code = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        if CFStringIsEncodingAvailable(code) {
            let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(code))
            if let text = String(data: data, encoding: encoding),
               let roundtrip = text.data(using: encoding, allowLossyConversion: false) {
                return (text, roundtrip)
            }
        }
        #if os(Linux)
        // Swift Foundation on Linux reports GB18030 as available, then fails
        // String decoding. iconv keeps the same lossless round-trip check.
        guard let utf8 = iconvConvert(data, from: "GB18030", to: "UTF-8"),
              let text = String(data: utf8, encoding: .utf8),
              let roundtrip = iconvConvert(Data(text.utf8), from: "UTF-8", to: "GB18030")
        else { return nil }
        return (text, roundtrip)
        #else
        return nil
        #endif
    }

    #if os(Linux)
    private static func iconvConvert(_ data: Data, from: String, to: String) -> Data? {
        guard let converter = iconv_open(to, from) else { return nil }
        defer { iconv_close(converter) }
        var input = Array(data)
        var output = [UInt8](repeating: 0, count: max(16, data.count * 4 + 8))
        var inLeft = input.count
        var outLeft = output.count
        let status: Int = input.withUnsafeMutableBytes { inBuf in
            output.withUnsafeMutableBytes { outBuf in
                var inPtr = inBuf.baseAddress?.assumingMemoryBound(to: CChar.self)
                var outPtr = outBuf.baseAddress?.assumingMemoryBound(to: CChar.self)
                return iconv(converter, &inPtr, &inLeft, &outPtr, &outLeft)
            }
        }
        guard status != -1, inLeft == 0 else { return nil }
        return Data(output.prefix(output.count - outLeft))
    }
    #endif

    private static func pdf(_ url: URL, into writer: inout Writer, progress: Progress?) throws {
        #if canImport(PDFKit)
        var hasText = false
        var failedRecognition = false
        try PDFProcessor.forEachTextPage(url, progress: progress) { index, page in
            guard page.numberOfCharacters <= outputLimit else { throw tooLarge }
            try writer.append("## 第 \(index + 1) 页\n\n")
            switch try PDFPageText.read(page, pageNumber: index + 1) {
            case let .text(text, recognized):
                if recognized { try writer.append("> \(PDFPageText.notice)\n\n") }
                try writer.append(escape(text.trimmingCharacters(in: .whitespacesAndNewlines)))
                hasText = true
            case .blank:
                try writer.append("（此页没有可提取的文字层。）")
            case .unavailable:
                failedRecognition = true
                try writer.append("（此页没有可提取的文字层。）（本机文字识别未完成。）")
            }
            try writer.append("\n\n")
        }
        guard hasText else {
            throw Failure(failedRecognition ? "未能完成本机文字识别，请选取少量页面重试。"
                          : "此 PDF 没有文字层，本机文字识别也没有找到清晰的文字。")
        }
        #else
        throw Failure("此设备不支持 PDF 文字提取。")
        #endif
    }

    /// Escape plain content before placing it into Markdown headings, paragraphs or table cells.
    static func escape(_ text: String, cell: Bool = false) -> String {
        var result = ""
        for c in text.unicodeScalars {
            switch c {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\n" where cell: result += "<br>"
            case "\\", "*", "_", "[", "]", "#", "|", "~", "`":
                result += "\\"
                result.unicodeScalars.append(c)
            default: result.unicodeScalars.append(c)
            }
        }
        return result
    }

    struct Table {
        private(set) var rows = [[String]]()
        private var width = 0

        mutating func add(_ row: [String]) throws {
            width = max(width, row.count)
            guard width <= 256, (rows.count + 1) * width <= 120_000 else {
                throw Failure("表格最多支持 256 列和 12 万个单元格，请先拆分。")
            }
            rows.append(row)
        }

        func write(into writer: inout Writer) throws {
            guard width > 0 else { throw Failure("表格中没有可读取的行。") }
            for (index, row) in rows.enumerated() {
                try writer.append("|")
                for i in 0..<width {
                    let value = i < row.count ? escape(row[i], cell: true) : ""
                    try writer.append(" \(value) |")
                }
                try writer.append("\n")
                if index == 0 { try writer.append("|" + String(repeating: " --- |", count: width) + "\n") }
            }
        }
    }

    /// Share strict decoding and quoting with Notes. For round-trip table
    /// imports keep empty physical records, including sparse leading rows.
    static func delimitedRows(_ data: Data, tab: Bool) throws -> [[String]] {
        let text = try decode(data, allowWindowsChinese: true, tableLimit: 8 * 1024 * 1024)
        return try parse(text, delimiter: tab ? 9 : 44, preserveBlankRows: true).rows
    }

    /// Byte-wise parsing keeps delimiters, doubled quotes and quoted newlines unambiguous in UTF-8.
    private static func parse(_ text: String, delimiter: UInt8, preserveBlankRows: Bool = false) throws -> Table {
        enum Field { case start, plain, quoted, closed }
        var table = Table()
        var row = [String]()
        var bytes = [UInt8]()
        var state = Field.start
        let malformed = Failure("表格的引号格式不正确。字段内的双引号请写成两个连续的双引号。")
        func finishField() throws {
            guard row.count < 256 else { throw Failure("表格超过 256 列，请先拆分。") }
            row.append(String(decoding: bytes, as: UTF8.self))
            bytes.removeAll(keepingCapacity: true)
            state = .start
        }
        func finishRow() throws {
            if row.isEmpty && state == .start { return }
            try finishField()
            try table.add(row)
            row = []
        }
        for (offset, byte) in text.utf8.enumerated() {
            if offset % 4096 == 0 { try Task.checkCancellation() }
            if state == .quoted {
                if byte == 34 { state = .closed } else { bytes.append(byte) }
            } else if byte == delimiter {
                try finishField()
            } else if byte == 10 {
                if preserveBlankRows && row.isEmpty && state == .start {
                    try table.add([""])
                } else {
                    try finishRow()
                }
            } else if byte == 34 {
                guard state == .start || state == .closed else { throw malformed }
                if state == .closed { bytes.append(byte) }
                state = .quoted
            } else {
                guard state != .closed else { throw malformed }
                state = .plain
                bytes.append(byte)
            }
        }
        guard state != .quoted else { throw malformed }
        try finishRow()
        return table
    }
}
