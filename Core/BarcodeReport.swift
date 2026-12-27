import Foundation

/// A file or page without a readable code remains visible in the report.
/// Identical payloads on separate labels must never be coalesced.
struct BarcodeReport: Sendable {
    struct Code: Equatable, Sendable {
        let format: String
        let payload: String
        let binary: Bool

        init?(format: String, text: String?, data: Data?) {
            self.format = format
            if let text, !text.isEmpty, !text.utf8.contains(0) {
                payload = text
                binary = false
            } else if let data = data ?? text.map({ Data($0.utf8) }), !data.isEmpty {
                payload = data.base64EncodedString()
                binary = true
            } else {
                return nil
            }
        }
        var label: String { binary ? format + " · Base64" : format }
    }

    struct Sheet: Sendable {
        let source: String
        let page: Int?
        let codes: [Code]
        let unreadable: Int

        var title: String {
            if let page { return "\(source) · \(page)" }
            return source
        }
    }

    enum Limit: Error { case exceeded }
    static let maxSheets = 200
    static let maxCodes = 2048
    static let maxBytes = 4 * 1024 * 1024
    private(set) var sheets: [Sheet] = []
    private(set) var count = 0
    private var payloadBytes = 0

    mutating func append(source: String, page: Int?, codes: [Code], unreadable: Int = 0) throws {
        guard sheets.count < Self.maxSheets, codes.count <= Self.maxCodes - count else { throw Limit.exceeded }
        var bytes = payloadBytes
        for code in codes {
            guard code.payload.utf8.count <= Self.maxBytes - bytes else { throw Limit.exceeded }
            bytes += code.payload.utf8.count
        }
        sheets.append(Sheet(source: source, page: page, codes: codes, unreadable: unreadable))
        payloadBytes = bytes
        count += codes.count
    }

    /// Plain text only. No clickable links, HTML, spreadsheet expressions or network requests.
    func text(empty: String, unreadable: String) -> String {
        sheets.enumerated().map { number, sheet in
            var rows = ["[\(number + 1)] \(sheet.title)"]
            if sheet.codes.isEmpty && sheet.unreadable == 0 { rows.append(empty) }
            for code in sheet.codes {
                rows += [code.label, code.payload]
            }
            if sheet.unreadable > 0 { rows.append("\(unreadable) × \(sheet.unreadable)") }
            return rows.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }
}
