import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Recover a missing DOCX suffix only for the standard package structure
/// understood by OfficeText. Read three fixed members, never follow links.
final class NoteDocumentPackage: NSObject, XMLParserDelegate {
    private enum Part: String, CaseIterable {
        case types = "[Content_Types].xml"
        case relationships = "_rels/.rels"
        case document = "word/document.xml"
    }

    private let part: Part
    private var depth = 0
    private var rootNamespace: String?
    private var found = false

    private init(_ part: Part) { self.part = part }

    static func validate(_ copy: URL) throws {
        let archive = try Data(contentsOf: copy, options: .mappedIfSafe)
        let invalid = ImportFailure.message("无法确认文件是有效的 DOCX 文档。请用 Word 打开原件，另存为未加密的 .docx 文件后重选。")
        for part in Part.allCases {
            try Task.checkCancellation()
            let xml: Data
            do {
                xml = try OfficeText.archiveMember(archive, name: part.rawValue)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw invalid
            }
            // Match OfficeText's XML restrictions before starting the parser.
            guard !xml.contains(0), String(data: xml, encoding: .utf8) != nil,
                  xml.range(of: Data("<!DOCTYPE".utf8)) == nil,
                  xml.range(of: Data("<!ENTITY".utf8)) == nil else { throw invalid }
            let reader = NoteDocumentPackage(part)
            let parser = XMLParser(data: xml)
            parser.shouldProcessNamespaces = true
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            parser.delegate = reader
            let parsed = parser.parse()
            try Task.checkCancellation()
            guard parsed, parser.parserError == nil, reader.depth == 0, reader.found else { throw invalid }
        }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        depth += 1
        guard depth <= 128, !Task.isCancelled else { parser.abortParsing(); return }
        if depth == 1 {
            switch part {
            case .types:
                guard elementName == "Types",
                      namespaceURI == "http://schemas.openxmlformats.org/package/2006/content-types"
                else { parser.abortParsing(); return }
            case .relationships:
                guard elementName == "Relationships",
                      namespaceURI == "http://schemas.openxmlformats.org/package/2006/relationships"
                else { parser.abortParsing(); return }
            case .document:
                guard elementName == "document",
                      namespaceURI == "http://schemas.openxmlformats.org/wordprocessingml/2006/main" ||
                      namespaceURI == "http://purl.oclc.org/ooxml/wordprocessingml/main"
                else { parser.abortParsing(); return }
            }
            rootNamespace = namespaceURI
            return
        }
        guard depth == 2, namespaceURI == rootNamespace else { return }
        switch part {
        case .types:
            guard elementName == "Override", attributeDict["PartName"] == "/word/document.xml" else { return }
            guard attributeDict["ContentType"] == "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"
            else { parser.abortParsing(); return }
        case .relationships:
            guard elementName == "Relationship",
                  attributeDict["Type"] == "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" ||
                  attributeDict["Type"] == "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"
            else { return }
            guard (attributeDict["TargetMode"] ?? "Internal") == "Internal",
                  attributeDict["Target"] == "word/document.xml" || attributeDict["Target"] == "/word/document.xml"
            else { parser.abortParsing(); return }
        case .document:
            guard elementName == "body" else { return }
        }
        guard !found else { parser.abortParsing(); return }
        found = true
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        depth -= 1
    }
}
