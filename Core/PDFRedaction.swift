import Foundation

/// Geometry for permanent redaction. A mark is stored in page points with a
/// top-left origin, matching the preview. The exporter paints these boxes and
/// flattens the page so the covered text is no longer selectable.
enum PDFRedaction {
    static let phrasesLimit = 20
    static let matchLimit = 200

    static func phrases(in text: String) -> [String] {
        var seen = Set<String>()
        var result = [String]()
        for line in text.split(whereSeparator: \.isNewline) {
            let phrase = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty, phrase.count <= 80, seen.insert(phrase).inserted else { continue }
            result.append(phrase)
            if result.count == phrasesLimit { break }
        }
        return result
    }

    /// Expand a match so anti-aliased edges and a following punctuation mark
    /// cannot remain readable beside the black box.
    static func padded(_ rect: CGRect, in page: CGRect, padding: CGFloat = 1.5) -> CGRect? {
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else { return nil }
        let grown = rect.insetBy(dx: -padding, dy: -padding).intersection(page)
        guard !grown.isNull, grown.width > 0.5, grown.height > 0.5 else { return nil }
        return grown
    }

    static func manualBox(x: Double, y: Double, width: Double, height: Double, page: CGSize) -> CGRect? {
        guard [x, y, width, height].allSatisfy(\.isFinite), width > 0.02, height > 0.02,
              page.width > 0, page.height > 0 else { return nil }
        let rect = CGRect(x: x * page.width, y: y * page.height,
                          width: width * page.width, height: height * page.height)
        return padded(rect, in: CGRect(origin: .zero, size: page), padding: 0)
    }

    static func merged(_ rects: [CGRect]) -> [CGRect] {
        var boxes = rects.filter { $0.width > 0 && $0.height > 0 }
        var changed = true
        while changed {
            changed = false
            var next = [CGRect]()
            while let current = boxes.popLast() {
                if let index = next.firstIndex(where: { $0.insetBy(dx: -1, dy: -1).intersects(current) }) {
                    next[index] = next[index].union(current)
                    changed = true
                } else if let index = boxes.firstIndex(where: { $0.insetBy(dx: -1, dy: -1).intersects(current) }) {
                    boxes[index] = boxes[index].union(current)
                    changed = true
                } else {
                    next.append(current)
                }
            }
            boxes = next
        }
        return boxes.sorted { $0.minY == $1.minY ? $0.minX < $1.minX : $0.minY < $1.minY }
    }

    static func covers(_ sample: CGRect, marks: [CGRect]) -> Bool {
        marks.contains { $0.insetBy(dx: -0.5, dy: -0.5).contains(sample) }
    }
}
