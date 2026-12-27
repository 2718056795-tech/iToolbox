import Foundation

/// Some PDF fonts map the printed Han glyph to a radical. Match either spelling
/// in queries and privacy checks. Never rewrite file names, document text, or
/// exported numbers with a broad compatibility normalization.
enum SearchIdeographs {
    private static let kangxi: [Unicode.Scalar] = (0x2F00...0x2FD5).compactMap { value in
        guard let original = Unicode.Scalar(value) else { return nil }
        let mapped = String(original).precomposedStringWithCompatibilityMapping.unicodeScalars
        guard mapped.count == 1, let other = mapped.first, other.value <= 0xFFFF else { return original }
        return other
    }

    // Unlike Kangxi radicals, most of these everyday simplified shapes have
    // no compatibility decomposition. Do not equate partial forms (氵, 忄)
    // to full characters, or simplified characters to traditional characters.
    private static let simplified: [Unicode.Scalar: Unicode.Scalar] = [
        "⻅": "见", "⻉": "贝", "⻋": "车", "⻓": "长", "⻔": "门", "⻙": "韦",
        "⻚": "页", "⻛": "风", "⻜": "飞", "⻢": "马", "⻥": "鱼", "⻦": "鸟",
        "⻧": "卤", "⻨": "麦", "⻩": "黄", "⻪": "黾", "⻬": "齐", "⻮": "齿",
        "⻰": "龙", "⻳": "龟"
    ]

    static func scalar(_ original: Unicode.Scalar) -> Unicode.Scalar {
        switch original.value {
        case 0x2F00...0x2FD5: return kangxi[Int(original.value) - 0x2F00]
        case 0x2E80...0x2EF3: return simplified[original] ?? original
        default: return original
        }
    }

    /// Collect only spellings which actually occur in a page. A Cartesian
    /// expansion of a phrase containing many radicals would be unbounded.
    /// Return each spelling to PDFKit for positioning. No normalized text or
    /// offset ever supplies a redaction rectangle.
    struct Spellings {
        private(set) var variants: [[String]]
        private let targets: [(index: Int, key: String)]
        private let hasRadicalQuery: Bool
        private var remaining: Int

        init(_ phrases: [String], budget: Int) {
            variants = phrases.map { [$0] }
            var words = [(Int, String)]()
            var changed = false
            for (i, phrase) in phrases.enumerated() {
                let key = Self.fold(phrase)
                if key != phrase { changed = true }
                if key.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
                    words.append((i, key))
                }
            }
            targets = words
            hasRadicalQuery = changed
            remaining = budget
        }

        private static func fold(_ text: String) -> String {
            var out = ""
            for char in text.unicodeScalars { out.unicodeScalars.append(SearchIdeographs.scalar(char)) }
            return out
        }

        mutating func collect(in text: String) throws -> Bool {
            try Task.checkCancellation()
            guard !targets.isEmpty else { return true }
            if !hasRadicalQuery && !text.unicodeScalars.contains(where: { (0x2E80...0x2FD5).contains($0.value) }) {
                return true
            }
            let mapped = Self.fold(text) as NSString
            let actual = text as NSString
            guard mapped.length == actual.length else { return false }
            for (index, key) in targets {
                var offset = 0
                while offset < mapped.length {
                    try Task.checkCancellation()
                    let r = mapped.range(of: key, options: .caseInsensitive,
                                         range: NSRange(location: offset, length: mapped.length - offset))
                    guard r.location != NSNotFound, r.length > 0 else { break }
                    let spelling = actual.substring(with: r)
                    if !variants[index].contains(where: { $0.caseInsensitiveCompare(spelling) == .orderedSame }) {
                        guard remaining > 0 else { return false }
                        variants[index].append(spelling)
                        remaining -= 1
                    }
                    offset = NSMaxRange(r)
                }
            }
            return true
        }
    }
}
