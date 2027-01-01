import PDFKit
import UIKit

/// Extract filled rectangles and long rules from the page content stream.
/// Glyph outlines are stroked paths with tiny bounds; those stay in the text
/// layer and must not become DrawingML boxes.
enum PDFWordVectors {
    static func extract(_ page: PDFPage, points: CGSize) throws -> [WordShape] {
        try Task.checkCancellation()
        guard let ref = page.pageRef else { return [] }
        let angle = (page.rotation % 360 + 360) % 360
        guard angle % 90 == 0,
              let layout = PDFRaster.png.layout(mediaBox: ref.getBoxRect(.mediaBox),
                                                cropBox: ref.getBoxRect(.cropBox),
                                                sourceRotation: angle, rotation: 0),
              let data = content(ref),
              let text = String(data: data, encoding: .isoLatin1) ?? String(data: data, encoding: .ascii)
        else { return [] }
        return shapes(in: tokenize(text), crop: layout.crop, rotation: angle, points: points)
    }

    private struct State {
        var ctm = CGAffineTransform.identity
        var fill: UInt32 = 0
        var stroke: UInt32 = 0
        var fillSpace = "DeviceGray"
        var strokeSpace = "DeviceGray"
        var lineWidth: CGFloat = 1
        var rects = [CGRect]()
        var point: CGPoint?
        var segments = [(CGPoint, CGPoint)]()
    }

    private static func shapes(in tokens: [String], crop: CGRect, rotation: Int, points: CGSize) -> [WordShape] {
        var state = State()
        var stack = [State]()
        var result = [WordShape]()
        var index = 0
        while index < tokens.count {
            guard stack.count <= 256, result.count < 4096,
                  state.rects.count < 4096, state.segments.count < 4096, !Task.isCancelled else { return [] }
            let token = tokens[index]
            switch token {
            case "q":
                stack.append(state)
            case "Q":
                state = stack.popLast() ?? State()
            case "cm" where index >= 6:
                if let matrix = matrix(tokens, at: index) {
                    state.ctm = matrix.concatenating(state.ctm)
                }
            case "w" where index >= 1:
                if let width = Double(tokens[index - 1]) { state.lineWidth = CGFloat(width) }
            case "g" where index >= 1:
                if let gray = Double(tokens[index - 1]) { state.fill = rgb(gray, gray, gray) }
            case "G" where index >= 1:
                if let gray = Double(tokens[index - 1]) { state.stroke = rgb(gray, gray, gray) }
            case "rg" where index >= 3:
                if let r = Double(tokens[index - 3]), let g = Double(tokens[index - 2]), let b = Double(tokens[index - 1]) {
                    state.fill = rgb(r, g, b)
                }
            case "RG" where index >= 3:
                if let r = Double(tokens[index - 3]), let g = Double(tokens[index - 2]), let b = Double(tokens[index - 1]) {
                    state.stroke = rgb(r, g, b)
                }
            case "k" where index >= 4:
                if let color = cmyk(tokens, at: index) { state.fill = color }
            case "K" where index >= 4:
                if let color = cmyk(tokens, at: index) { state.stroke = color }
            case "cs" where index >= 1:
                state.fillSpace = tokens[index - 1]
            case "CS" where index >= 1:
                state.strokeSpace = tokens[index - 1]
            case "sc", "scn":
                if let color = components(tokens, at: index, space: state.fillSpace) { state.fill = color }
            case "SC", "SCN":
                if let color = components(tokens, at: index, space: state.strokeSpace) { state.stroke = color }
            case "m" where index >= 2:
                if let x = Double(tokens[index - 2]), let y = Double(tokens[index - 1]) {
                    state.point = CGPoint(x: x, y: y).applying(state.ctm)
                }
            case "h":
                if let start = state.segments.first?.0, let end = state.point, start != end {
                    state.segments.append((end, start))
                }
            case "l" where index >= 2:
                if let x = Double(tokens[index - 2]), let y = Double(tokens[index - 1]), let start = state.point {
                    let end = CGPoint(x: x, y: y).applying(state.ctm)
                    state.segments.append((start, end))
                    state.point = end
                }
            case "re" where index >= 4:
                if let x = Double(tokens[index - 4]), let y = Double(tokens[index - 3]),
                   let w = Double(tokens[index - 2]), let h = Double(tokens[index - 1]) {
                    state.rects.append(CGRect(x: x, y: y, width: w, height: h).applying(state.ctm))
                }
            case "f", "f*", "F", "B", "B*", "b", "b*", "S", "s":
                let filled = token == "f" || token == "f*" || token == "F" || token.hasPrefix("B") || token.hasPrefix("b")
                let stroked = token == "S" || token == "s" || token.hasPrefix("B") || token.hasPrefix("b")
                for rect in state.rects {
                    if let shape = shape(rect, fill: filled ? state.fill : nil,
                                         stroke: stroked ? state.stroke : nil,
                                         lineWidth: state.lineWidth, crop: crop, rotation: rotation, points: points) {
                        result.append(shape)
                    }
                }
                state.rects.removeAll()
                // UIKit fills a banner as m/l/h/f, not as `re`. Keep that path
                // when it is an axis-aligned rectangle.
                if filled, let rect = rectangle(state.segments) {
                    if let shape = shape(rect, fill: state.fill, stroke: stroked ? state.stroke : nil,
                                         lineWidth: state.lineWidth, crop: crop, rotation: rotation, points: points) {
                        result.append(shape)
                    }
                } else if stroked {
                    for segment in state.segments {
                        if let shape = rule(segment.0, segment.1, stroke: state.stroke, lineWidth: state.lineWidth,
                                            crop: crop, rotation: rotation, points: points) {
                            result.append(shape)
                        }
                    }
                }
                state.segments.removeAll()
                state.point = nil
            case "n":
                state.rects.removeAll()
                state.segments.removeAll()
                state.point = nil
            default:
                break
            }
            index += 1
        }
        return result
    }

    private static func shape(_ pdfRect: CGRect, fill: UInt32?, stroke: UInt32?, lineWidth: CGFloat,
                              crop: CGRect, rotation: Int, points: CGSize) -> WordShape? {
        let box = pdfRect.standardized
        // Ignore hairlines that are really glyph pieces, and ignore full-page paper.
        let longRule = (box.width >= 24 && box.height <= 6) || (box.height >= 24 && box.width <= 6)
        let block = box.width >= 12 && box.height >= 8
        guard longRule || block, box.width < points.width * 0.98 || box.height < points.height * 0.98 else { return nil }
        guard let rect = display(box, crop: crop, rotation: rotation, points: points) else { return nil }
        // Keep the source width. The sample rules are about 0.2 pt; raising
        // them to 0.25 pt, or leaving the PDF default of 1 pt, prints too heavy.
        let width = lineWidth.isFinite && lineWidth > 0 ? lineWidth : 0.2
        return WordShape(rect: rect, fill: fill, stroke: stroke, lineWidth: width)
    }

    /// A closed path of horizontal and vertical edges is the same banner UIKit
    /// writes instead of `re`. Diagonal artwork stays out.
    private static func rectangle(_ segments: [(CGPoint, CGPoint)]) -> CGRect? {
        guard segments.count == 4 else { return nil }
        var xs = [CGFloat](), ys = [CGFloat]()
        for (start, end) in segments {
            let dx = abs(end.x - start.x), dy = abs(end.y - start.y)
            guard (dx <= 0.8 && dy >= 1) || (dy <= 0.8 && dx >= 1) else { return nil }
            xs.append(start.x); xs.append(end.x)
            ys.append(start.y); ys.append(end.y)
        }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
              maxX - minX >= 1, maxY - minY >= 1 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Horizontal or vertical strokes become thin rectangles. Diagonal rules
    /// stay out, because an axis-aligned box would cover nearby text.
    private static func rule(_ start: CGPoint, _ end: CGPoint, stroke: UInt32, lineWidth: CGFloat,
                             crop: CGRect, rotation: Int, points: CGSize) -> WordShape? {
        let width = lineWidth.isFinite && lineWidth > 0 ? lineWidth : 0.2
        let dx = abs(end.x - start.x), dy = abs(end.y - start.y)
        let box: CGRect
        if dy <= 0.8, dx >= 24 {
            box = CGRect(x: min(start.x, end.x), y: min(start.y, end.y) - width / 2, width: dx, height: max(width, 0.2))
        } else if dx <= 0.8, dy >= 24 {
            box = CGRect(x: min(start.x, end.x) - width / 2, y: min(start.y, end.y), width: max(width, 0.2), height: dy)
        } else {
            return nil
        }
        guard let rect = display(box, crop: crop, rotation: rotation, points: points) else { return nil }
        return WordShape(rect: rect, fill: stroke, stroke: nil, lineWidth: 0)
    }

    private static func cmyk(_ tokens: [String], at index: Int) -> UInt32? {
        guard let c = Double(tokens[index - 4]), let m = Double(tokens[index - 3]),
              let y = Double(tokens[index - 2]), let k = Double(tokens[index - 1]) else { return nil }
        return rgb((1 - c) * (1 - k), (1 - m) * (1 - k), (1 - y) * (1 - k))
    }

    private static func components(_ tokens: [String], at index: Int, space: String) -> UInt32? {
        let name = space.split(separator: "/").last.map(String.init) ?? space
        if name == "DeviceGray" || name == "CalGray", index >= 1, let gray = Double(tokens[index - 1]) {
            return rgb(gray, gray, gray)
        }
        if name == "DeviceCMYK", let color = cmyk(tokens, at: index) { return color }
        var values = [Double]()
        var cursor = index - 1
        while cursor >= 0 && values.count < 4, let value = Double(tokens[cursor]) {
            values.append(value)
            cursor -= 1
        }
        values.reverse()
        switch values.count {
        case 1: return rgb(values[0], values[0], values[0])
        case 3: return rgb(values[0], values[1], values[2])
        case 4: return rgb((1 - values[0]) * (1 - values[3]), (1 - values[1]) * (1 - values[3]),
                           (1 - values[2]) * (1 - values[3]))
        default: return nil
        }
    }

    private static func matrix(_ tokens: [String], at index: Int) -> CGAffineTransform? {
        guard let a = Double(tokens[index - 6]), let b = Double(tokens[index - 5]),
              let c = Double(tokens[index - 4]), let d = Double(tokens[index - 3]),
              let e = Double(tokens[index - 2]), let f = Double(tokens[index - 1]) else { return nil }
        return CGAffineTransform(a: a, b: b, c: c, d: d, tx: e, ty: f)
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    // Bitmap artwork is already retained. Give up optional vector recovery
    // on very large streams rather than allocating millions of Swift tokens.
    private static let contentLimit = 2 * 1024 * 1024
    private static func content(_ page: CGPDFPage) -> Data? {
        guard let dictionary = page.dictionary else { return nil }
        var stream: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(dictionary, "Contents", &stream), let stream {
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(stream, &format) as Data?,
                  data.count <= contentLimit else { return nil }
            return data
        }
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Contents", &array), let array else { return nil }
        var data = Data()
        for i in 0..<CGPDFArrayGetCount(array) {
            var item: CGPDFStreamRef?
            guard CGPDFArrayGetStream(array, i, &item), let item else { continue }
            var format = CGPDFDataFormat.raw
            if let part = CGPDFStreamCopyData(item, &format) {
                guard CFDataGetLength(part) < contentLimit - data.count, !Task.isCancelled else { return nil }
                data.append(part as Data)
                data.append(0x0a)
            }
        }
        return data.isEmpty ? nil : data
    }

    private static func tokenize(_ text: String) -> [String] {
        var tokens = [String]()
        var current = ""
        var depth = 0
        var escaped = false
        var comment = false
        for character in text {
            if comment {
                if character == "\n" || character == "\r" { comment = false }
                continue
            }
            if depth > 0 {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "(" {
                    depth += 1
                } else if character == ")" {
                    depth -= 1
                }
                continue
            }
            if character == "%" {
                if !current.isEmpty { tokens.append(current); current = "" }
                comment = true
                continue
            }
            if character == "(" {
                if !current.isEmpty { tokens.append(current); current = "" }
                depth = 1
                continue
            }
            if character.isWhitespace || "[]{}<>".contains(character) {
                if !current.isEmpty { tokens.append(current); current = "" }
                continue
            }
            current.append(character)
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func display(_ box: CGRect, crop: CGRect, rotation: Int, points: CGSize) -> CGRect? {
        guard box.width > 0, box.height > 0, crop.insetBy(dx: -1, dy: -1).intersects(box) else { return nil }
        let clipped = box.intersection(crop)
        guard !clipped.isEmpty else { return nil }
        switch rotation {
        case 0:
            return CGRect(x: clipped.minX - crop.minX, y: crop.maxY - clipped.maxY,
                          width: clipped.width, height: clipped.height)
        case 90:
            return CGRect(x: clipped.minY - crop.minY, y: clipped.minX - crop.minX,
                          width: clipped.height, height: clipped.width)
        case 180:
            return CGRect(x: crop.maxX - clipped.maxX, y: clipped.minY - crop.minY,
                          width: clipped.width, height: clipped.height)
        default:
            return CGRect(x: crop.maxY - clipped.maxY, y: crop.maxX - clipped.maxX,
                          width: clipped.height, height: clipped.width)
        }
    }
}
