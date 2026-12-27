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
        let requestFailed: Bool
        let usedFallback: Bool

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

    mutating func append(source: String, page: Int?, codes: [Code], unreadable: Int = 0,
                         requestFailed: Bool = false, usedFallback: Bool = false) throws {
        guard sheets.count < Self.maxSheets, codes.count <= Self.maxCodes - count else { throw Limit.exceeded }
        var bytes = payloadBytes
        for code in codes {
            guard code.payload.utf8.count <= Self.maxBytes - bytes else { throw Limit.exceeded }
            bytes += code.payload.utf8.count
        }
        sheets.append(Sheet(source: source, page: page, codes: codes, unreadable: unreadable,
                            requestFailed: requestFailed, usedFallback: usedFallback))
        payloadBytes = bytes
        count += codes.count
    }

    // One physical line per field. A QR can itself contain a format name,
    // a blank line or a fake page heading. JSON preserves the original text.
    private static func field(_ value: String) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let data = try? encoder.encode(value) else { return nil }
        return String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\u{85}", with: "\\u0085")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// Plain text only. No clickable links, HTML, spreadsheet expressions or network requests.
    func text(empty: String, unreadable: String, failed: String = "Scan failed") -> String {
        sheets.enumerated().map { number, sheet in
            let title = sheet.title
            let heading = title.contains(where: \.isNewline)
                ? Self.field(title) ?? "Base64 " + Data(title.utf8).base64EncodedString() : title
            var rows = ["[\(number + 1)] \(heading)"]
            if sheet.codes.isEmpty {
                if sheet.requestFailed { rows.append(failed) }
                else if sheet.unreadable == 0 { rows.append(empty) }
            }
            for code in sheet.codes {
                if code.payload.contains(where: \.isNewline) {
                    if let field = Self.field(code.payload) {
                        rows += [code.label + " · JSON", field]
                    } else {
                        rows += [code.label + " · UTF-8 Base64", Data(code.payload.utf8).base64EncodedString()]
                    }
                } else {
                    rows += [code.label, code.payload]
                }
            }
            if sheet.unreadable > 0 { rows.append("\(unreadable) × \(sheet.unreadable)") }
            return rows.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }
}

extension BarcodeReport {
    /// One detector pass, in reading order. Bounds use top-left image pixels.
    /// A linear code may produce many thin, non-overlapping scanline boxes.
    struct Reading {
        let code: Code
        let bounds: CGRect

        fileprivate struct Key: Hashable {
            let format: String
            let binary: Bool
            let bytes: Data
        }

        fileprivate var key: Key {
            Key(format: code.format, binary: code.binary, bytes: Data(code.payload.utf8))
        }
    }

    /// Reconcile only within one page, before appending to the report. Keep
    /// every distinct location, even when the payload and format are identical.
    static func physicalCodes(_ readings: [Reading], width: Int, height: Int,
                              pixels: () throws -> [UInt8], check: () throws -> Void) throws -> [Code] {
        try check()
        guard readings.count <= maxCodes else { throw Limit.exceeded }
        var groups = [Reading.Key: [Int]]()
        var remaining = maxBytes
        for (index, reading) in readings.enumerated() {
            remaining -= reading.code.payload.utf8.count
            guard remaining >= 0 else { throw Limit.exceeded }
            groups[reading.key, default: []].append(index)
        }

        // One independent pixel pass only when Vision repeats a Code 128.
        // Its checksum-confirmed anchors separate stacked and adjacent labels.
        var regions = [Data: [CGRect]]()
        var gray = [UInt8]()
        if groups.contains(where: { $0.key.format == "Code 128" && !$0.key.binary && $0.value.count > 1 }) {
            gray = try pixels()
            let anchors = try Code128Reader.scan(gray, width: width, height: height, check: check)
            for anchor in anchors {
                try check()
                if let box = barBounds(anchor, gray, width: width, height: height) {
                    regions[Data(anchor.bytes), default: []].append(box)
                }
            }
        }

        var keep = Array(repeating: true, count: readings.count)
        for (key, indices) in groups where indices.count > 1 {
            let boxes = key.format == "Code 128" && !key.binary ? regions[key.bytes] ?? [] : []
            // Some Vision revisions supply one identical (even empty) box
            // for every scan. Use independent physical positions in that case.
            if !boxes.isEmpty, let first = indices.first,
               indices.allSatisfy({ readings[$0].bounds == readings[first].bounds }) {
                for index in indices.dropFirst(boxes.count) { keep[index] = false }
                continue
            }
            var seen = Set<Int>()
            var distinct = [CGRect]()
            for index in indices {
                try check()
                let box = readings[index].bounds
                let center = CGPoint(x: box.midX, y: box.midY)
                if let region = regionIndex(for: box, center: center, in: boxes,
                                            pixels: gray, width: width, height: height) {
                    keep[index] = seen.insert(region).inserted
                    if keep[index] { distinct.append(box) }
                } else if !box.isEmpty && box.midX.isFinite && box.midY.isFinite {
                    // Never merge on payload alone. A partial pixel decode of
                    // the page must not discard a second label seen by Vision.
                    let duplicate = distinct.contains { other in
                        if key.format == "Code 128" {
                            return BarcodeOverlap.sameMark(other, box)
                        }
                        let overlap = other.intersection(box)
                        return !overlap.isEmpty && overlap.width * overlap.height >=
                            0.7 * max(other.width * other.height, box.width * box.height)
                    }
                    if duplicate { keep[index] = false }
                    else { distinct.append(box) }
                }
            }
        }
        try check()
        return readings.indices.compactMap { keep[$0] ? readings[$0].code : nil }
    }

    /// Code128Reader supplies the first bar of a verified scan. Follow its
    /// stripe only while the ink is continuous, stopping at the first gap
    /// between labels. Both start and reversed stop begin with two modules.
    private static func barBounds(_ anchor: Code128Reader.Label, _ pixels: [UInt8],
                                  width: Int, height: Int) -> CGRect? {
        for vertical in [false, true] {
            let start = vertical ? anchor.y : anchor.x
            let row = vertical ? anchor.x : anchor.y
            let length = vertical ? height : width
            let rows = vertical ? width : height
            func sample(_ x: Int, _ y: Int) -> UInt8 {
                pixels[vertical ? x * width + y : y * width + x]
            }
            // Use the same per-line contrast and midpoint as Code128Reader.
            var low = UInt8.max, high = UInt8.min
            for x in 0..<length {
                let value = sample(x, row)
                low = min(low, value)
                high = max(high, value)
            }
            guard high - low >= 48 else { continue }
            let threshold = (Int(low) + Int(high)) / 2
            func dark(_ x: Int, _ y: Int) -> Bool { Int(sample(x, y)) < threshold }
            var firstEnd = start
            while firstEnd < length && dark(firstEnd, row) { firstEnd += 1 }
            let firstWidth = firstEnd - start
            guard firstWidth >= 2 else { continue }
            // In-symbol spaces are at most four modules. The quiet zone
            // is at least ten. Reject unbounded or ambiguous measurements.
            var end = firstEnd, x = firstEnd, bars = 1
            while x < length && x - end < firstWidth * 3 {
                if dark(x, row) {
                    if end != x { bars += 1 }
                    end = x + 1
                }
                x += 1
            }
            guard bars >= 13, x - end >= firstWidth * 3 else { continue }
            // A single probe pixel can leave the bar on a speckled raster.
            // Keep the label while the row still has ink inside the symbol,
            // and stop at the blank gap before the next label.
            func ink(_ y: Int) -> Bool {
                (start..<end).contains { dark($0, y) }
            }
            var top = row, bottom = row + 1
            while top > 0 && ink(top - 1) { top -= 1 }
            while bottom < rows && ink(bottom) { bottom += 1 }
            guard bottom - top >= 3 else { continue }
                return vertical ? CGRect(x: top, y: start, width: bottom - top, height: end - start)
                            : CGRect(x: start, y: top, width: end - start, height: bottom - top)
        }
        return nil
    }

    /// Thin scanlines can sit just outside a shortened bar box. Join them
    /// only when the same symbol's ink continues to that box.
    private static func regionIndex(for box: CGRect, center: CGPoint, in boxes: [CGRect],
                                    pixels: [UInt8], width: Int, height: Int) -> Int? {
        if let index = boxes.firstIndex(where: { $0.contains(center) }) { return index }
        guard !pixels.isEmpty, pixels.count == width * height, box.height <= 2 || box.width <= 2 else { return nil }
        let vertical = box.width <= 2 && box.height > box.width
        var best: (index: Int, distance: CGFloat)?
        for (index, region) in boxes.enumerated() {
            let overlaps = vertical
                ? box.minY < region.maxY && region.minY < box.maxY
                : box.minX < region.maxX && region.minX < box.maxX
            guard overlaps else { continue }
            let distance = vertical ? abs(center.x - region.midX) : abs(center.y - region.midY)
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        guard let best, inkContinues(from: box, to: boxes[best.index], vertical: vertical,
                                     pixels: pixels, width: width, height: height) else { return nil }
        return best.index
    }

    private static func inkContinues(from box: CGRect, to region: CGRect, vertical: Bool,
                                     pixels: [UInt8], width: Int, height: Int) -> Bool {
        let start = vertical ? Int(box.midX.rounded(.down)) : Int(box.midY.rounded(.down))
        let end = vertical ? Int(region.midX.rounded(.down)) : Int(region.midY.rounded(.down))
        let lower = min(start, end), upper = max(start, end)
        guard lower >= 0, upper < (vertical ? width : height) else { return false }
        let span = vertical
            ? max(0, Int(region.minY))..<min(height, Int(region.maxY))
            : max(0, Int(region.minX))..<min(width, Int(region.maxX))
        guard !span.isEmpty else { return false }
        for position in lower...upper {
            var ink = false
            for offset in span {
                let value = vertical ? pixels[offset * width + position] : pixels[position * width + offset]
                if value < 128 { ink = true; break }
            }
            if !ink { return false }
        }
        return true
    }
}
