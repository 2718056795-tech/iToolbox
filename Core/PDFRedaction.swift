import Foundation

/// Geometry for permanent redaction. A mark is stored in raster pixels with a
/// top-left origin, matching the preview. The exporter paints these boxes and
/// flattens the page so the covered text is no longer selectable.
enum PDFRedaction {
    static let phrasesLimit = 20
    static let lengthLimit = 80
    static let matchLimit = 200

    enum InputError: Error, Equatable {
        case tooMany
        case tooLong(line: Int)
    }

    static func phrases(in text: String) throws -> [String] {
        var seen = Set<String>()
        var result = [String]()
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let phrase = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { continue }
            guard phrase.count <= lengthLimit else { throw InputError.tooLong(line: index + 1) }
            guard seen.insert(phrase).inserted else { continue }
            guard result.count < phrasesLimit else { throw InputError.tooMany }
            result.append(phrase)
        }
        return result
    }

    /// Independent post-export scan. PDF and Vision may split one identifier
    /// across runs or recognize full-width digits. Preserve punctuation: 1.23
    /// and 123 are different terms. A blank check on a retained page cannot
    /// establish that the page is clear.
    struct KeywordCheck {
        private let terms: [String]

        init(_ phrases: [String]) {
            terms = phrases.map(Self.normalized)
        }

        var needed: Bool { !terms.isEmpty }

        func permits(_ text: String, allowEmpty: Bool) -> Bool {
            guard needed else { return true }
            let visible = Self.normalized(text)
            if visible.isEmpty && !allowEmpty { return false }
            return terms.allSatisfy { !$0.isEmpty && !visible.contains($0) }
        }

        private static func normalized(_ text: String) -> String {
            let folded = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            var output = ""
            for scalar in folded.unicodeScalars where !scalar.properties.isWhitespace &&
                !scalar.properties.isDefaultIgnorableCodePoint {
                output.unicodeScalars.append(SearchIdeographs.scalar(scalar))
            }
            return output
        }
    }

    /// Use exactly the visible crop, clockwise rotation, uniform scale and
    /// centering used by PDFRaster, including the final rounding to pixels.
    struct Layout {
        let crop: CGRect
        let rotation: Int
        let points: CGSize
        let pixels: CGRect

        init?(media: CGRect, crop: CGRect, rotation: Int) {
            guard rotation % 90 == 0,
                  let layout = PDFRaster.png.layout(mediaBox: media, cropBox: crop,
                                                     sourceRotation: rotation, rotation: 0),
                  max(layout.crop.width, layout.crop.height) < 30_000 else { return nil }
            self.crop = layout.crop
            self.rotation = (rotation % 360 + 360) % 360
            points = rotation % 180 == 0 ? layout.crop.size
                : CGSize(width: layout.crop.height, height: layout.crop.width)
            pixels = layout.target
        }

        func displayBox(_ rect: CGRect) -> CGRect? {
            guard !rect.isNull, !rect.isInfinite, !rect.isEmpty,
                  rect.minX.isFinite, rect.maxX.isFinite, rect.minY.isFinite, rect.maxY.isFinite else { return nil }
            let box = rect.intersection(crop)
            guard !box.isNull, !box.isEmpty else { return nil }
            switch rotation {
            case 0:
                return CGRect(x: box.minX - crop.minX, y: crop.maxY - box.maxY,
                              width: box.width, height: box.height)
            case 90:
                return CGRect(x: box.minY - crop.minY, y: box.minX - crop.minX,
                              width: box.height, height: box.width)
            case 180:
                return CGRect(x: crop.maxX - box.maxX, y: box.minY - crop.minY,
                              width: box.width, height: box.height)
            default:
                return CGRect(x: crop.maxY - box.maxY, y: crop.maxX - box.maxX,
                              width: box.height, height: box.width)
            }
        }

        func mark(_ rect: CGRect) -> CGRect? {
            guard let box = displayBox(rect) else { return nil }
            let scale = min(pixels.width / points.width, pixels.height / points.height)
            let target = CGRect(x: pixels.midX + (box.minX - points.width / 2) * scale,
                                y: pixels.midY + (box.minY - points.height / 2) * scale,
                                width: box.width * scale, height: box.height * scale)
            return padded(target, in: pixels, padding: max(2, 1.5 * scale))?.integral
        }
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
        guard [x, y, width, height].allSatisfy(\.isFinite), width >= 0.02, height >= 0.02,
              x >= 0, y >= 0, x + width <= 1, y + height <= 1,
              page.width.isFinite, page.height.isFinite, page.width > 0, page.height > 0 else { return nil }
        let rect = CGRect(x: x * page.width, y: y * page.height,
                          width: width * page.width, height: height * page.height)
        return padded(rect, in: CGRect(origin: .zero, size: page), padding: 0)
    }

    /// A uniform patch cannot substantiate an automatic text match. In
    /// particular, a misplaced selection on blank paper must fail even if
    /// the exporter correctly paints that (wrong) location black.
    static func hasVisibleDetail(_ pixels: UnsafeRawBufferPointer, width: Int, height: Int, box: CGRect) -> Bool {
        guard (1...2400).contains(width), (1...2400).contains(height), pixels.count == width * height * 4,
              !box.isEmpty, box == box.integral,
              CGRect(x: 0, y: 0, width: width, height: height).contains(box) else { return false }
        let first = (Int(box.minY) * width + Int(box.minX)) * 4
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) {
                let offset = (y * width + x) * 4
                for channel in 0..<3 where abs(Int(pixels[offset + channel]) - Int(pixels[first + channel])) > 12 {
                    return true
                }
            }
        }
        return false
    }

    /// Compare top-down RGBX buffers, one scanline at a time. Requiring
    /// retained pixels to match also rejects a blank or fully black page.
    static func verifiedPixels(before: UnsafeRawBufferPointer, after: UnsafeRawBufferPointer,
                               width: Int, height: Int, marks: [CGRect]) -> Bool {
        guard (1...2400).contains(width), (1...2400).contains(height),
              before.count == width * height * 4, after.count == before.count,
              let source = before.baseAddress, let output = after.baseAddress else { return false }
        let page = CGRect(x: 0, y: 0, width: width, height: height)
        guard marks.allSatisfy({ !$0.isEmpty && $0 == $0.integral && page.contains($0) }) else { return false }
        let ordered = marks.sorted { $0.minX < $1.minX }
        for y in 0..<height {
            let row = y * width * 4
            if !ordered.contains(where: { y >= Int($0.minY) && y < Int($0.maxY) }),
               memcmp(source.advanced(by: row), output.advanced(by: row), width * 4) == 0 { continue }
            var end = 0
            var next = 0
            for x in 0..<width {
                while next < ordered.count, Int(ordered[next].minX) <= x {
                    let box = ordered[next]
                    if y >= Int(box.minY), y < Int(box.maxY) { end = max(end, Int(box.maxX)) }
                    next += 1
                }
                let offset = (y * width + x) * 4
                for i in offset..<(offset + 3) {
                    if x < end {
                        if after[i] > 8 { return false }
                    } else if abs(Int(before[i]) - Int(after[i])) > 12 {
                        return false
                    }
                }
            }
        }
        return true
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
