import Foundation

/// In-memory suggestions for a single explicit selection. Only the original
/// spelling can be passed to PDFKit. The normalized digits never leave the
/// matcher. Shape and check digits are a heuristic, not proof of identity.
struct RedactionSuggestions {
    enum Kind: Equatable { case mainlandID, mobile, card }

    struct Item: Identifiable {
        let id: Int
        let kind: Kind
        let display: String
        let page: Int
        fileprivate let spelling: String
        fileprivate(set) var occurrences = 1
    }

    static let limit = 60
    static let pageLimit = 120_000
    private static let totalLimit = 4_000_000
    private(set) var items: [Item] = []
    private(set) var skipped: [Int] = []
    private(set) var truncated = false
    private(set) var checkedPages = 0
    private var total = 0

    /// Same UTF-16 length before and after this restricted mapping. Accept a
    /// few common hyphen and space variants without crossing line boundaries.
    private static func folded(_ original: String) -> String {
        var result = ""
        result.reserveCapacity(original.utf8.count)
        for u in original.unicodeScalars {
            switch u.value {
            case 0xff10...0xff19, 0xff38, 0xff58, 0xff0b:
                result.unicodeScalars.append(UnicodeScalar(UInt8(u.value - 0xfee0)))
            case 0x2010, 0x2011, 0xff0d: result.append("-")
            case 0xa0, 0x202f, 0x3000: result.append(" ")
            default: result.unicodeScalars.append(u)
            }
        }
        return result
    }

    private static let patterns: [(Kind, String)] = [
        (.mainlandID, #"[1-9][0-9]{5}[ -]?(?:18|19|20)[0-9]{6}[ -]?[0-9]{3}[0-9Xx]"#),
        (.mobile, #"(?:(?:\+?86)[ -]?)?1[3-9][0-9][ -]?[0-9]{4}[ -]?[0-9]{4}"#),
        (.card, #"[3-6][0-9]{3}(?:[ -]?[0-9]{4}){3}(?:[ -]?[0-9]{1,3})?"#)
    ]

    private static func validID(_ value: String) -> Bool {
        let digits = value.dropLast().compactMap(\.wholeNumberValue)
        guard digits.count == 17, let last = value.uppercased().last else { return false }
        let year = digits[6...9].reduce(0) { $0 * 10 + $1 }
        let month = digits[10] * 10 + digits[11], day = digits[12] * 10 + digits[13]
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...12).contains(month), day >= 1, day <= days[month - 1] else { return false }
        let weights = [7,9,10,5,8,4,2,1,6,3,7,9,10,5,8,4,2]
        let sum = zip(digits, weights).reduce(0) { $0 + $1.0 * $1.1 }
        return last == Array("10X98765432")[sum % 11]
    }

    private static func validCard(_ digits: String) -> Bool {
        guard (16...19).contains(digits.count), Set(digits).count > 1 else { return false }
        var sum = 0
        for (index, c) in digits.reversed().enumerated() {
            guard var n = c.wholeNumberValue else { return false }
            if index % 2 == 1 { n *= 2 }
            sum += n > 9 ? n - 9 : n
        }
        return sum.isMultiple(of: 10)
    }

    mutating func consider(_ raw: String?, page: Int) throws {
        try Task.checkCancellation()
        guard let raw, !raw.isEmpty, !truncated, raw.utf16.count <= Self.pageLimit,
              raw.utf16.count <= Self.totalLimit - total, raw.contains(where: { !$0.isWhitespace }) else {
            skipped.append(page)
            return
        }
        total += raw.utf16.count
        let folded = Self.folded(raw)
        let original = raw as NSString, normalized = folded as NSString
        guard original.length == normalized.length else { skipped.append(page); return }
        checkedPages += 1
        for (kind, body) in Self.patterns {
            let re = try NSRegularExpression(pattern: "(?<![0-9A-Za-z])" + body + "(?![0-9A-Za-z])")
            let matches = re.matches(in: folded, range: NSRange(location: 0, length: normalized.length))
            for match in matches {
                try Task.checkCancellation()
                let spelling = original.substring(with: match.range)
                let value = normalized.substring(with: match.range).filter { $0 != "-" && $0 != " " }
                if kind == .mainlandID && !Self.validID(value) { continue }
                if kind == .card && !Self.validCard(value) { continue }
                if let i = items.firstIndex(where: { $0.spelling == spelling }) {
                    items[i].occurrences += 1
                    continue
                }
                guard items.count < Self.limit else {
                    truncated = true
                    return
                }
                let label = String(value.prefix(3)) + " •••• " + String(value.suffix(4))
                items.append(Item(id: items.count, kind: kind, display: label, page: page, spelling: spelling))
            }
        }
    }

    func adding(_ selected: Set<Int>, to entered: String) throws -> String {
        let additions = items.filter { selected.contains($0.id) }.map(\.spelling)
        let combined = ([entered] + additions).joined(separator: "\n")
        return try PDFRedaction.phrases(in: combined).joined(separator: "\n")
    }
}
