import Foundation

/// Build a diagnostic content stream in memory only. Replace the operator
/// in "re W n" with a space so no text, path, paint or byte offset moves.
/// Never search inside text, names, comments, dictionaries or inline images.
enum PDFClipOperators {
    private static func space(_ byte: UInt8) -> Bool {
        byte == 0 || byte == 9 || byte == 10 || byte == 12 || byte == 13 || byte == 32
    }

    private static func endsToken(_ byte: UInt8) -> Bool {
        switch byte {
        case 37, 40, 41, 47, 60, 62, 91, 93, 123, 125: return true
        default: return space(byte)
        }
    }

    static func comparison(_ stream: Data) throws -> Data? {
        try variants(stream)?.unclipped
    }

    private enum Argument { case string, array }

    private struct Matrix {
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0

        func concatenated(with parent: Matrix) -> Matrix {
            Matrix(
                a: a * parent.a + b * parent.c,
                b: a * parent.b + b * parent.d,
                c: c * parent.a + d * parent.c,
                d: c * parent.b + d * parent.d,
                e: e * parent.a + f * parent.c + parent.e,
                f: e * parent.b + f * parent.d + parent.f
            )
        }

        func apply(_ x: Double, _ y: Double) -> (Double, Double) {
            (a * x + c * y + e, b * x + d * y + f)
        }

        var scale: Double { max((a * a + b * b).squareRoot(), (c * c + d * d).squareRoot()) }
    }

    private struct RGB {
        let r, g, b: Double

        func matches(_ other: RGB) -> Bool {
            abs(r - other.r) <= 0.02 && abs(g - other.g) <= 0.02 && abs(b - other.b) <= 0.02
        }

        static func from(_ values: [Double]) -> RGB? {
            switch values.count {
            case 1: return RGB(r: values[0], g: values[0], b: values[0])
            case 3: return RGB(r: values[0], g: values[1], b: values[2])
            case 4:
                let k = values[3]
                return RGB(r: (1 - values[0]) * (1 - k), g: (1 - values[1]) * (1 - k), b: (1 - values[2]) * (1 - k))
            default: return nil
            }
        }
    }

    private struct GraphicsState {
        var ctm = Matrix()
        var lineWidth = 1.0
        var fill: RGB? = RGB(r: 0, g: 0, b: 0)
        var stroke: RGB? = RGB(r: 0, g: 0, b: 0)
    }

    private struct TextAnchor {
        let x, y, size: Double
        let glyphs: Int
        let color: RGB
    }

    private struct PathTracker {
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        var points = 0
        var hasCurve = false
        var isRectangle = false

        mutating func add(_ pt: (Double, Double)) {
            guard pt.0.isFinite, pt.1.isFinite else { return }
            if pt.0 < minX { minX = pt.0 }
            if pt.0 > maxX { maxX = pt.0 }
            if pt.1 < minY { minY = pt.1 }
            if pt.1 > maxY { maxY = pt.1 }
        }

        mutating func reset() {
            minX = .infinity; maxX = -.infinity
            minY = .infinity; maxY = -.infinity
            points = 0
            hasCurve = false
            isRectangle = false
        }

        var hasBounds: Bool { minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite }
        var width: Double { maxX - minX }
        var height: Double { maxY - minY }
    }

    /// Both controls originate from the same stream. The second leaves
    /// clipping and text advances intact but paints no glyphs. A contrasting
    /// background alone must never authenticate an invisible text layer.
    /// Only an explicit ink check may leave the first stream unchanged.
    /// When `suppressGlyphOutlines` is true, fine faux-bold glyph contour
    /// strokes matching a nearby text run's exact fill colour are also
    /// converted from `S`/`s` to `n` in `withoutText` so thin stroked CJK
    /// glyphs keep their real ink difference against the underlying paper.
    static func variants(_ stream: Data, allowUnclippedText: Bool = false,
                         suppressGlyphOutlines: Bool = false) throws
        -> (unclipped: Data, withoutText: Data)? {
        try Task.checkCancellation()
        guard !stream.isEmpty, stream.count <= 2 * 1024 * 1024 else { return nil }
        var bytes = [UInt8](stream)
        var i = 0, changes = 0
        var stack = [UInt8]()
        var hide = [Int]()
        var suppressStrokes = [Int]()
        var inText = false, showsText = false, arrayText = false
        var argument: Argument?
        var wasRectangle = false
        var pending: Int?
        var pendingComplexClip = false
        var complexClipActive = false
        var complexClipStack = [Bool]()

        // Lightweight graphics/text state for faux-bold glyph contour detection.
        var gState = GraphicsState()
        var gStack = [GraphicsState]()
        var path = PathTracker()
        var tm = Matrix()
        var fontSize = 1.0
        var leading = 0.0
        var numbers = [Double]()
        var lastGlyphCount = 0
        var arrayGlyphCount = 0
        var anchors = [TextAnchor]()

        func parseNumber(_ slice: ArraySlice<UInt8>) -> Double? {
            guard !slice.isEmpty, slice.count <= 48 else { return nil }
            let str = String(decoding: slice, as: UTF8.self)
            guard let v = Double(str), v.isFinite else { return nil }
            return v
        }

        while i < bytes.count {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            let start = i, c = bytes[i]
            i += 1
            if space(c) { continue }
            if c == 37 { // %
                while i < bytes.count, bytes[i] != 10, bytes[i] != 13 { i += 1 }
                continue
            }
            if let location = pending {
                guard c == 110, i == bytes.count || endsToken(bytes[i]) else { return nil }
                bytes[location] = 32
                changes += 1
                pending = nil
                if suppressGlyphOutlines { path.reset(); numbers.removeAll(keepingCapacity: true) }
                continue
            }
            if pendingComplexClip {
                guard c == 110, i == bytes.count || endsToken(bytes[i]) else { return nil }
                pendingComplexClip = false
                if suppressGlyphOutlines { path.reset(); numbers.removeAll(keepingCapacity: true) }
                continue
            }
            let followsRectangle = wasRectangle
            wasRectangle = false
            let previous = argument
            argument = nil
            switch c {
            case 40: // nested literal, including escaped parentheses and backslashes
                var depth = 1
                var literalLen = 0
                while i < bytes.count, depth > 0 {
                    let b = bytes[i]
                    i += 1
                    if b == 92 {
                        guard i < bytes.count else { return nil }
                        i += 1
                        literalLen += 1
                    } else if b == 40 { depth += 1; literalLen += 1 }
                    else if b == 41 { depth -= 1; if depth > 0 { literalLen += 1 } }
                    else { literalLen += 1 }
                }
                guard depth == 0 else { return nil }
                if inText && i > start + 2 {
                    if stack.isEmpty { argument = .string; lastGlyphCount = max(1, literalLen) }
                    else if stack.count == 1 && stack.last == 93 {
                        arrayText = true
                        arrayGlyphCount += max(1, literalLen)
                    }
                }
            case 47: // name
                while i < bytes.count, !endsToken(bytes[i]) { i += 1 }
                if suppressGlyphOutlines && stack.isEmpty { numbers.removeAll(keepingCapacity: true) }
            case 60:
                if i < bytes.count, bytes[i] == 60 {
                    i += 1
                    stack.append(62)
                } else {
                    var digits = 0
                    while i < bytes.count, bytes[i] != 62 {
                        if !space(bytes[i]) {
                            if allowUnclippedText {
                                switch bytes[i] {
                                case 48...57, 65...70, 97...102: break
                                default: return nil
                                }
                            }
                            digits += 1
                        }
                        i += 1
                    }
                    guard i < bytes.count else { return nil }
                    i += 1
                    if inText && digits > 0 {
                        let count = max(1, digits / 4)
                        if stack.isEmpty { argument = .string; lastGlyphCount = count }
                        else if stack.count == 1 && stack.last == 93 {
                            arrayText = true
                            arrayGlyphCount += count
                        }
                    }
                }
            case 62:
                guard i < bytes.count, bytes[i] == 62, stack.popLast() == 62 else { return nil }
                i += 1
            case 91:
                if stack.isEmpty { arrayText = false; arrayGlyphCount = 0 }
                stack.append(93)
            case 93:
                guard stack.popLast() == 93 else { return nil }
                if stack.isEmpty && arrayText { argument = .array; lastGlyphCount = max(1, arrayGlyphCount) }
            case 41, 123, 125: return nil
            default:
                while i < bytes.count, !endsToken(bytes[i]) { i += 1 }
                guard stack.isEmpty else { continue }
                let token = bytes[start..<i]
                let begin = token.elementsEqual("BT".utf8)
                if begin || token.elementsEqual("Tr".utf8) {
                    guard hide.count < 32_000 else { return nil }
                    hide.append(i)
                }
                if allowUnclippedText {
                    if token.elementsEqual("q".utf8) {
                        guard complexClipStack.count < 256 else { return nil }
                        complexClipStack.append(complexClipActive)
                    } else if token.elementsEqual("Q".utf8) {
                        if let prev = complexClipStack.popLast() {
                            complexClipActive = prev
                        } else if complexClipActive {
                            return nil
                        }
                    } else if begin {
                        guard !inText, !complexClipActive else { return nil }
                        inText = true
                    } else if token.elementsEqual("ET".utf8) {
                        guard inText else { return nil }
                        inText = false
                    } else if inText && previous == .string && (token.elementsEqual("Tj".utf8)
                              || token.elementsEqual("'".utf8) || token.elementsEqual("\"".utf8)) {
                        showsText = true
                    } else if inText && previous == .array && token.elementsEqual("TJ".utf8) {
                        showsText = true
                    }
                }
                if token.elementsEqual("BI".utf8) || token.elementsEqual("ID".utf8)
                    || token.elementsEqual("EI".utf8) {
                    return nil
                }
                if token.elementsEqual("W*".utf8) {
                    guard allowUnclippedText, !complexClipStack.isEmpty else { return nil }
                    pendingComplexClip = true
                    complexClipActive = true
                } else if token.elementsEqual("W".utf8) {
                    if followsRectangle {
                        pending = start
                    } else if allowUnclippedText && !complexClipStack.isEmpty {
                        pendingComplexClip = true
                        complexClipActive = true
                    } else {
                        return nil
                    }
                } else { wasRectangle = token.elementsEqual("re".utf8) }

                if suppressGlyphOutlines {
                    if let v = parseNumber(token) {
                        if numbers.count >= 8 { numbers.removeFirst() }
                        numbers.append(v)
                    } else {
                        let op = String(decoding: token, as: UTF8.self)
                        switch op {
                        case "q":
                            if gStack.count < 256 { gStack.append(gState) }
                        case "Q":
                            if let prev = gStack.popLast() { gState = prev }
                        case "cm":
                            if numbers.count >= 6 {
                                let n = numbers.suffix(6)
                                let m = Matrix(a: n[n.startIndex], b: n[n.startIndex + 1],
                                               c: n[n.startIndex + 2], d: n[n.startIndex + 3],
                                               e: n[n.startIndex + 4], f: n[n.startIndex + 5])
                                gState.ctm = m.concatenated(with: gState.ctm)
                            }
                        case "w":
                            if let w = numbers.last, w >= 0 { gState.lineWidth = w }
                        case "cs":
                            gState.fill = nil
                        case "CS":
                            gState.stroke = nil
                        case "g", "rg", "k", "sc", "scn":
                            let expected = op == "g" ? 1 : op == "rg" ? 3 : op == "k" ? 4 : numbers.count
                            if expected > 0, numbers.count >= expected {
                                gState.fill = RGB.from(Array(numbers.suffix(expected)))
                            } else {
                                gState.fill = nil
                            }
                        case "G", "RG", "K", "SC", "SCN":
                            let expected = op == "G" ? 1 : op == "RG" ? 3 : op == "K" ? 4 : numbers.count
                            if expected > 0, numbers.count >= expected {
                                gState.stroke = RGB.from(Array(numbers.suffix(expected)))
                            } else {
                                gState.stroke = nil
                            }
                        case "BT":
                            tm = Matrix()
                        case "Tm":
                            if numbers.count >= 6 {
                                let n = numbers.suffix(6)
                                tm = Matrix(a: n[n.startIndex], b: n[n.startIndex + 1],
                                            c: n[n.startIndex + 2], d: n[n.startIndex + 3],
                                            e: n[n.startIndex + 4], f: n[n.startIndex + 5])
                            }
                        case "Td":
                            if numbers.count >= 2 {
                                let n = numbers.suffix(2)
                                tm = Matrix(a: 1, b: 0, c: 0, d: 1, e: n[n.startIndex], f: n[n.startIndex + 1])
                                    .concatenated(with: tm)
                            }
                        case "TD":
                            if numbers.count >= 2 {
                                let n = numbers.suffix(2)
                                let ty = n[n.startIndex + 1]
                                leading = -ty
                                tm = Matrix(a: 1, b: 0, c: 0, d: 1, e: n[n.startIndex], f: ty)
                                    .concatenated(with: tm)
                            }
                        case "TL":
                            if let v = numbers.last { leading = v }
                        case "T*":
                            tm = Matrix(a: 1, b: 0, c: 0, d: 1, e: 0, f: -leading).concatenated(with: tm)
                        case "Tf":
                            if let s = numbers.last { fontSize = abs(s) }
                        case "Tj", "TJ", "'", "\"":
                            if op == "'" || op == "\"" {
                                tm = Matrix(a: 1, b: 0, c: 0, d: 1, e: 0, f: -leading).concatenated(with: tm)
                            }
                            if let color = gState.fill, anchors.count < 32_000 {
                                let origin = gState.ctm.apply(tm.e, tm.f)
                                let size = tm.scale * fontSize * gState.ctm.scale
                                if origin.0.isFinite, origin.1.isFinite, size.isFinite, size > 0 {
                                    anchors.append(TextAnchor(x: origin.0, y: origin.1, size: size,
                                                              glyphs: max(1, lastGlyphCount), color: color))
                                }
                            }
                        case "re":
                            if numbers.count >= 4 {
                                let n = numbers.suffix(4)
                                let x = n[n.startIndex], y = n[n.startIndex + 1]
                                let w = n[n.startIndex + 2], h = n[n.startIndex + 3]
                                path.isRectangle = path.points == 0
                                path.add(gState.ctm.apply(x, y))
                                path.add(gState.ctm.apply(x + w, y))
                                path.add(gState.ctm.apply(x + w, y + h))
                                path.add(gState.ctm.apply(x, y + h))
                                path.points += 1
                            }
                        case "m", "l":
                            if numbers.count >= 2 {
                                let n = numbers.suffix(2)
                                path.isRectangle = false
                                path.add(gState.ctm.apply(n[n.startIndex], n[n.startIndex + 1]))
                                path.points += 1
                            }
                        case "c", "v", "y":
                            let need = op == "c" ? 6 : 4
                            if numbers.count >= need {
                                let n = Array(numbers.suffix(need))
                                path.isRectangle = false
                                path.hasCurve = true
                                for pair in stride(from: 0, to: need, by: 2) {
                                    path.add(gState.ctm.apply(n[pair], n[pair + 1]))
                                }
                                path.points += 1
                            }
                        case "S", "s":
                            if path.hasBounds, let strokeColor = gState.stroke {
                                let thickness = gState.lineWidth * gState.ctm.scale
                                let extent = max(path.width, path.height)
                                let outline = (path.hasCurve && path.points >= 4)
                                    || (!path.isRectangle && path.points >= 10 && thickness <= 0.3 && extent <= 18)
                                if outline && thickness > 0 && thickness <= 0.5 && extent < 48 {
                                    let matched = anchors.contains { anchor in
                                        anchor.color.matches(strokeColor)
                                            && path.minY >= anchor.y - max(anchor.size * 0.8, 6)
                                            && path.maxY <= anchor.y + max(anchor.size * 1.8, 12)
                                            && path.minX >= anchor.x - max(anchor.size * 0.8, 6)
                                            && path.maxX <= anchor.x + max(anchor.size * Double(anchor.glyphs) * 1.6, 24)
                                    }
                                    if matched { suppressStrokes.append(start) }
                                }
                            }
                            path.reset()
                        case "n", "f", "F", "f*", "B", "b", "B*", "b*":
                            path.reset()
                        default:
                            break
                        }
                        numbers.removeAll(keepingCapacity: true)
                    }
                }
            }
            guard stack.count <= 64 else { return nil }
        }
        try Task.checkCancellation()
        guard pending == nil, !pendingComplexClip, !complexClipActive, stack.isEmpty, !inText,
              changes > 0 || (allowUnclippedText && showsText) else { return nil }
        var baseNoText = [UInt8](stream)
        for loc in suppressStrokes { baseNoText[loc] = 110 } // 'n' (end path without painting)
        let invisible = Data(" 3 Tr ".utf8)
        let size = baseNoText.count + hide.count * invisible.count
        guard size <= 2 * 1024 * 1024 else { return nil }
        var noText = Data()
        noText.reserveCapacity(size)
        var copied = 0
        for (index, offset) in hide.enumerated() {
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            noText.append(contentsOf: baseNoText[copied..<offset])
            noText.append(invisible)
            copied = offset
        }
        noText.append(contentsOf: baseNoText[copied...])
        return (Data(bytes), noText)
    }
}
