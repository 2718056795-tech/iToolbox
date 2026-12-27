import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(Compression)
import Compression
#endif

/// Read only the main document part of a conventional, single-disk DOCX.
/// No file paths are extracted to disk and no relationship targets are opened.
enum OfficeText {
    private static let invalid = DocumentMarkdown.Failure("无法读取 DOCX 正文。请使用完整、未加密的标准 Word 文档。")
    private static let limit = DocumentMarkdown.Failure("DOCX 正文过大或结构过于复杂，请先拆分文档。")

    static func convert(_ archive: Data, into writer: inout DocumentMarkdown.Writer) throws {
        let xml = try archiveMember(archive, name: "word/document.xml")
        try Task.checkCancellation()
        // Reject DTDs before XMLParser can expand internal entities. Only accept UTF-8 XML.
        guard !xml.contains(0), String(data: xml, encoding: .utf8) != nil,
              xml.range(of: Data("<!DOCTYPE".utf8)) == nil, xml.range(of: Data("<!ENTITY".utf8)) == nil else {
            throw invalid
        }
        let parser = XMLParser(data: xml)
        let reader = BodyReader()
        reader.writer = writer
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let parsed = parser.parse()
        try Task.checkCancellation()
        if let error = reader.failure { throw error }
        guard parsed, parser.parserError == nil, reader.depth == 0, reader.foundBody else { throw invalid }
        guard reader.hasText else { throw DocumentMarkdown.Failure("DOCX 正文中没有可提取的文字。") }
        writer = reader.writer
    }

    /// Only read one exact member into memory. Never follow a path or use
    /// any archive-provided name as a destination in the filesystem.
    static func archiveMember(_ data: Data, name: String, limit maximum: Int = 8 * 1024 * 1024) throws -> Data {
        let part = Data(name.utf8)
        // Bounds are checked on the whole fixed header before reading any fields within it.
        func u16(_ p: Int) -> Int { Int(data[p]) | Int(data[p + 1]) << 8 }
        func u32(_ p: Int) -> Int { u16(p) | u16(p + 2) << 16 }
        let count = data.count
        guard data.startIndex == 0, count >= 22,
              let end = stride(from: count - 22, through: max(0, count - 65_557), by: -1)
                .first(where: { u32($0) == 0x06054b50 && $0 + 22 + u16($0 + 20) == count }),
              u32(end + 4) == 0, u16(end + 8) == u16(end + 10) else { throw invalid }
        let entries = u16(end + 10)
        let directory = u32(end + 16)
        guard entries <= 4096, directory + u32(end + 12) == end else { throw invalid }
        var entry: Int?
        var position = directory
        for _ in 0..<entries {
            try Task.checkCancellation()
            guard position + 46 <= end, u32(position) == 0x02014b50 else { throw invalid }
            let name = position + 46
            let nameEnd = name + u16(position + 28)
            let next = nameEnd + u16(position + 30) + u16(position + 32)
            guard next <= end else { throw invalid }
            if data[name..<nameEnd].elementsEqual(part) {
                guard entry == nil else { throw invalid }
                entry = position
            }
            position = next
        }
        guard position == end, let p = entry else { throw invalid }
        let flags = u16(p + 8), method = u16(p + 10), checksum = u32(p + 16)
        let compressed = u32(p + 20), size = u32(p + 24), local = u32(p + 42)
        guard flags & 0x2041 == 0, u16(p + 34) == 0, size > 0, compressed > 0,
              local + 30 <= directory, u32(local) == 0x04034b50,
              u16(local + 6) == flags, u16(local + 8) == method,
              u16(local + 26) == part.count else { throw invalid }
        guard size <= maximum else { throw limit }
        // Bit 3 indicates a trailing data descriptor instead of sizes in the local header.
        if flags & 8 == 0 {
            guard u32(local + 14) == checksum, u32(local + 18) == compressed,
                  u32(local + 22) == size else { throw invalid }
        }
        let start = local + 30 + part.count + u16(local + 28)
        guard start + compressed <= directory,
              data[(local + 30)..<(local + 30 + part.count)].elementsEqual(part) else { throw invalid }
        let xml: Data
        switch method {
        case 0:
            guard compressed == size else { throw invalid }
            xml = data.subdata(in: start..<(start + size))
        case 8:
            #if canImport(Compression)
            // Apple's COMPRESSION_ZLIB consumes raw DEFLATE. One spare byte detects excess output.
            var decoded = Data(count: size + 1)
            let length = decoded.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size + 1,
                                              src.bindMemory(to: UInt8.self).baseAddress! + start, compressed,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard length == size else { throw invalid }
            decoded.removeLast()
            xml = decoded
            #else
            throw DocumentMarkdown.Failure("此设备不支持解压 DOCX 正文。")
            #endif
        default: throw invalid
        }
        var crc = UInt32.max
        for (index, byte) in xml.enumerated() {
            if index % 16_384 == 0 { try Task.checkCancellation() }
            crc = (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xff)]
        }
        guard Int(~crc) == checksum else { throw invalid }
        return xml
    }

    private static let crcTable: [UInt32] = (0..<256).map {
        var entry = UInt32($0)
        for _ in 0..<8 { entry = (entry >> 1) ^ (entry & 1 == 0 ? 0 : 0xedb88320) }
        return entry
    }

    private final class BodyReader: NSObject, XMLParserDelegate {
        var writer = DocumentMarkdown.Writer()
        var failure: Error?
        var depth = 0
        var foundBody = false
        var hasText = false
        private var inBody = false
        private var reading = false
        private var ignored: Int?
        private var prefix = ""
        private var paragraph = ""
        private var tableDepth = 0
        private var table = DocumentMarkdown.Table()
        private var row = [String]()
        private var cell = ""
        private var rows = 0

        private func word(_ uri: String?) -> Bool {
            uri == "http://schemas.openxmlformats.org/wordprocessingml/2006/main" ||
            uri == "http://purl.oclc.org/ooxml/wordprocessingml/main"
        }

        private func stop(_ parser: XMLParser, _ error: Error) {
            if failure == nil { failure = error }
            parser.abortParsing()
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            depth += 1
            guard depth <= 128, !Task.isCancelled else { stop(parser, limit); return }
            guard ignored == nil, word(namespaceURI) else { return }
            if elementName == "body" { foundBody = true; inBody = true; return }
            guard inBody else { return }
            switch elementName {
            case "del", "drawing", "pict", "object", "moveFrom": ignored = depth
            case "p": prefix = ""; paragraph = ""
            case "pStyle":
                let style = (attributeDict["w:val"] ?? attributeDict["val"] ?? "").lowercased().replacingOccurrences(of: " ", with: "")
                if let n = style.last?.wholeNumberValue, n > 0, style.dropLast() == "heading" || style.dropLast() == "标题" {
                    prefix = String(repeating: "#", count: min(6, n + 1)) + " "
                }
            case "numPr": prefix = "- "
            case "t": reading = true
            case "tab": paragraph += "\t"
            case "br", "cr": paragraph += "\n"
            case "tbl": tableDepth += 1
            case "tr" where tableDepth == 1: row = []
            case "tc" where tableDepth == 1: cell = ""
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard reading, ignored == nil else { return }
            guard paragraph.utf8.count + string.utf8.count <= DocumentMarkdown.outputLimit else {
                stop(parser, DocumentMarkdown.tooLarge); return
            }
            paragraph += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            defer { depth -= 1 }
            if ignored == depth { ignored = nil; return }
            guard ignored == nil, word(namespaceURI), inBody else { return }
            do {
                switch elementName {
                case "body": inBody = false
                case "t": reading = false
                case "p":
                    let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
                    paragraph = ""
                    guard !text.isEmpty else { return }
                    hasText = true
                    if tableDepth > 0 {
                        guard cell.utf8.count + text.utf8.count <= DocumentMarkdown.outputLimit else {
                            throw DocumentMarkdown.tooLarge
                        }
                        if !cell.isEmpty { cell += "\n" }
                        cell += text
                    } else {
                        try writer.append(prefix + DocumentMarkdown.escape(text) + "\n\n")
                    }
                case "tc" where tableDepth == 1:
                    guard row.count < 256 else { throw limit }
                    row.append(cell)
                case "tr" where tableDepth == 1 && !row.isEmpty:
                    try table.add(row)
                    rows += 1
                case "tbl":
                    tableDepth -= 1
                    if tableDepth == 0 && rows > 0 {
                        try table.write(into: &writer)
                        try writer.append("\n")
                        table = DocumentMarkdown.Table()
                        rows = 0
                    }
                default: break
                }
            } catch { stop(parser, error) }
        }
    }
}
