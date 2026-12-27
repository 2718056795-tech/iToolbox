#if canImport(PDFKit)
import PDFKit

/// Apply the same checks to document search and export. Metadata, bookmarks,
/// annotation bodies and words outside the visible crop are not search text.
enum PDFTextVisibility {
    static func mayIndex(_ page: PDFPage) throws -> Bool {
        guard try isUncovered(page), page.bounds(for: .cropBox) == page.bounds(for: .mediaBox) else { return false }
        return try useNativeText(page, checkingPaint: true)
    }

    /// Page copies do not carry the source catalog. A layer turned off in
    /// the original can otherwise become visible in a merged or rotated copy.
    /// A metadata-only rewrite can keep simple PDF form fields. XFA, actions
    /// and optional layers are still unsafe even in that mode.
    static func hasStableAppearance(_ page: PDFPage, keepingForm: Bool = false) -> Bool {
        guard let ref = page.pageRef, let dictionary = ref.dictionary, let root = ref.document?.catalog else {
            return false
        }
        func has(_ object: CGPDFDictionaryRef, _ name: String) -> Bool {
            var value: CGPDFObjectRef?
            return CGPDFDictionaryGetObject(object, name, &value)
        }
        guard !["OCProperties", "Perms", "AA", "Collection", "AF"].contains(where: { has(root, $0) }),
              !["AA", "AF", "PresSteps"].contains(where: { has(dictionary, $0) }) else { return false }
        var entry: CGPDFDictionaryRef?
        if has(root, "AcroForm") {
            guard keepingForm, CGPDFDictionaryGetDictionary(root, "AcroForm", &entry), let form = entry,
                  !has(form, "XFA"), !has(form, "SigFlags") else { return false }
        }
        if has(root, "Names") {
            guard CGPDFDictionaryGetDictionary(root, "Names", &entry), let names = entry,
                  !has(names, "EmbeddedFiles"), !has(names, "JavaScript") else { return false }
        }
        if CGPDFDictionaryGetDictionary(root, "OpenAction", &entry), let action = entry {
            var name: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(action, "S", &name), let name, String(cString: name) == "GoTo",
                  !has(action, "Next") else { return false }
        }
        return true
    }

    static func isUncovered(_ page: PDFPage) throws -> Bool {
        guard hasStableAppearance(page), let dictionary = page.pageRef?.dictionary else { return false }
        // Allow ordinary links without an appearance stream. Check the low-level
        // array too, since PDFKit can omit unrecognised annotation subtypes.
        guard page.annotations.allSatisfy({ $0.type == "Link" || $0.type == "/Link" }) else { return false }
        var object: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(dictionary, "Annots", &object) else { return true }
        var list: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &list), let list else { return false }
        for i in 0..<CGPDFArrayGetCount(list) {
            try Task.checkCancellation()
            var item: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(list, i, &item), let item, isPlainLink(item) else { return false }
        }
        return true
    }

    static func isPlainLink(_ item: CGPDFDictionaryRef) -> Bool {
        var type: UnsafePointer<CChar>?
        var object: CGPDFObjectRef?
        guard CGPDFDictionaryGetName(item, "Subtype", &type), let type, String(cString: type) == "Link",
              !CGPDFDictionaryGetObject(item, "AP", &object) else { return false }
        var border: CGPDFArrayRef?
        var style: CGPDFDictionaryRef?
        var width: CGPDFReal = 0
        if CGPDFDictionaryGetObject(item, "BS", &object) {
            guard CGPDFDictionaryGetDictionary(item, "BS", &style), let style else { return false }
            return CGPDFDictionaryGetNumber(style, "W", &width) && width == 0
        }
        guard CGPDFDictionaryGetArray(item, "Border", &border), let border else { return false }
        return CGPDFArrayGetNumber(border, 2, &width) && width == 0
    }

    /// Native words on a page containing invisible text can be stale OCR or
    /// unrelated to the visible ink. Keep just the rendered page for mixed
    /// documents, or recognize the rendered pixels for explicit text output.
    static func useNativeText(_ page: PDFPage, checkingPaint: Bool = false) throws -> Bool {
        try Task.checkCancellation()
        guard let ref = page.pageRef, let table = CGPDFOperatorTableCreate() else { return false }
        defer { CGPDFOperatorTableRelease(table) }
        var object: CGPDFObjectRef?
        if let root = ref.document?.catalog, CGPDFDictionaryGetObject(root, "OCProperties", &object) {
            return false
        }
        let state = Scan(table: table)
        CGPDFOperatorTableSetCallback(table, "Tr") { scanner, info in
            guard let state = Scan.get(info) else { return }
            var mode: CGPDFInteger = 0
            // Only the fill color is tracked. Never accept a white stroke,
            // clip-only glyph or an invisible OCR layer as a visible word.
            if !CGPDFScannerPopInteger(scanner, &mode) || mode != 0 { state.safe = false }
        }
        CGPDFOperatorTableSetCallback(table, "gs") { scanner, info in
            Scan.get(info)?.inspectGraphicsState(scanner)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            Scan.get(info)?.inspectObject(scanner)
        }
        state.trackInk()
        if !checkingPaint { state.trackMixedPaint() }
        // A text-only export or a search snippet lacks the pixel checks in
        // PDFWordArtwork. Drawing after text can conceal earlier glyphs even
        // if it is a stroke, a transformed hairline or a nested image. Decide
        // on paint, not path construction (a clip alone does not repaint).
        if checkingPaint {
            for op in ["Tj", "TJ", "'", "\""] {
                CGPDFOperatorTableSetCallback(table, op) { _, info in
                    guard let state = Scan.get(info) else { return }
                    state.hasText = true
                    if state.nearWhite { state.safe = false }
                }
            }
            CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
                Scan.get(info)?.scale(scanner)
            }
            CGPDFOperatorTableSetCallback(table, "W") { _, info in Scan.get(info)?.needsContrast = true }
            // An even-odd clip can cut a hole around just the minus sign.
            // Text-only results must use the rendered page in this case.
            CGPDFOperatorTableSetCallback(table, "W*") { _, info in Scan.get(info)?.safe = false }
            for op in ["BI", "ID", "EI"] {
                CGPDFOperatorTableSetCallback(table, op) { _, info in
                    guard let state = Scan.get(info) else { return }
                    if state.hasText { state.safe = false }
                    else { state.imageArea = .infinity }
                }
            }
            for op in ["f", "f*", "F", "B", "B*", "b", "b*", "S", "s", "sh"] {
                CGPDFOperatorTableSetCallback(table, op) { _, info in
                    guard let state = Scan.get(info) else { return }
                    if state.hasText { state.safe = false }
                    else { state.needsContrast = true }
                }
            }
        }
        let content = CGPDFContentStreamCreateWithPage(ref)
        defer { CGPDFContentStreamRelease(content) }
        state.inspect(content)
        try Task.checkCancellation()
        guard state.safe else { return false }
        let view = ref.getBoxRect(.cropBox).intersection(ref.getBoxRect(.mediaBox))
        if let map = state.coverage {
            guard try map.permits(page) else { return false }
            if map.needsContrast { return try contrast(page, ref: ref, view: view) }
            return true
        }
        guard checkingPaint, state.hasText else { return true }
        // A native folio or running header is not a transcript of a scan.
        // Sample placement area rather than the embedded image resolution:
        // even a high-resolution logo can occupy a small corner of a page.
        guard state.imageArea < view.width * view.height * 0.20 else { return false }
        if state.needsContrast { return try contrast(page, ref: ref, view: view) }
        return true
    }

    /// A clip or same-colour background can make native text fully invisible.
    /// In those cases, test the actual raster behind the glyphs. An ambiguous
    /// result never publishes the source string. OCR reads only visible pixels.
    private static func contrast(_ page: PDFPage, ref: CGPDFPage, view: CGRect) throws -> Bool {
        let count = page.numberOfCharacters
        guard count > 0, count <= 32_000, let text = page.string,
              text.utf16.count == count, let image = PDFRaster.recognition.render(ref) else { return false }
        let w = image.width, h = image.height
        guard let gray = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        let target = CGRect(x: 0, y: 0, width: w, height: h)
        gray.draw(image, in: target)
        guard let storage = gray.data else { return false }
        defer { withExtendedLifetime(gray) {} }
        let data = UnsafeRawBufferPointer(start: storage, count: w * h)
        let turn = CGFloat(ref.rotationAngle) * CGFloat.pi / 180
        let swapped = Int(ref.rotationAngle) % 180 != 0
        let scale = min(target.width / (swapped ? view.height : view.width),
                        target.height / (swapped ? view.width : view.height))
        let map = CGAffineTransform(translationX: target.midX, y: target.midY)
            .rotated(by: -turn).scaledBy(x: scale, y: scale).translatedBy(x: -view.midX, y: -view.midY)
        let indexing = WordGlyphBox.indexing(text, rotated: swapped) { page.characterBounds(at: $0) }
        guard indexing != .ambiguous else { return false }
        var offset = 0, budget = w * h * 4
        for character in text {
            if offset % 128 == 0 { try Task.checkCancellation() }
            if character.isNewline, indexing == .compact { continue }
            defer { offset += character.utf16.count }
            guard !character.isWhitespace else { continue }
            var rect = CGRect.null
            for i in offset..<(offset + character.utf16.count) {
                let box = page.characterBounds(at: i)
                if !box.isEmpty { rect = rect.union(box.standardized) }
            }
            guard !rect.isEmpty, rect.width.isFinite, rect.height.isFinite,
                  view.insetBy(dx: -0.5, dy: -0.5).contains(rect) else { return false }
            let pos = rect.applying(map).integral.intersection(target)
            guard !pos.isEmpty, !pos.isNull else { return false }
            let left = Int(pos.minX), right = Int(pos.maxX)
            let top = h - Int(pos.maxY), bottom = h - Int(pos.minY)
            budget -= (right - left) * (bottom - top)
            guard budget >= 0 else { return false }
            var low: UInt8 = 255, high: UInt8 = 0
            row: for y in top..<bottom {
                for x in left..<right {
                    let shade = data[y * w + x]
                    low = min(low, shade)
                    high = max(high, shade)
                    if Int(high) - Int(low) > 12 { break row }
                }
            }
            if Int(high) - Int(low) <= 12 { return false }
        }
        return true
    }

    private final class Scan {
        let table: CGPDFOperatorTableRef
        var safe = true
        var nearWhite = false
        var colored = false
        var inks: [(Bool, Bool, CGFloat)] = []
        var scaleArea: CGFloat = 1
        var imageArea: CGFloat = 0
        var needsContrast = false
        var hasText = false
        var coverage: PDFPaintCoverage?
        private var depth = 0
        private var remaining = 256

        init(table: CGPDFOperatorTableRef) { self.table = table }
        static func get(_ pointer: UnsafeMutableRawPointer?) -> Scan? {
            pointer.map { Unmanaged<Scan>.fromOpaque($0).takeUnretainedValue() }
        }

        // The text-only path rejects white strings. Mixed export can keep
        // white lettering on a dark band, but must verify the rendered ink
        // of each character before reassembling a multicolour amount.
        func trackInk() {
            CGPDFOperatorTableSetCallback(table, "q") { _, p in
                guard let state = Scan.get(p), state.safe else { return }
                guard state.inks.count < 256 else { state.safe = false; return }
                state.inks.append((state.nearWhite, state.colored, state.scaleArea))
                state.coverage?.save()
            }
            CGPDFOperatorTableSetCallback(table, "Q") { _, p in
                guard let state = Scan.get(p), state.safe else { return }
                guard let ink = state.inks.popLast() else { state.safe = false; return }
                (state.nearWhite, state.colored, state.scaleArea) = ink
                state.coverage?.restore()
            }
            CGPDFOperatorTableSetCallback(table, "g") { scanner, p in
                Scan.get(p)?.inspectComponents(scanner, expected: 1)
            }
            CGPDFOperatorTableSetCallback(table, "rg") { scanner, p in
                Scan.get(p)?.inspectComponents(scanner, expected: 3)
            }
            CGPDFOperatorTableSetCallback(table, "k") { scanner, p in
                Scan.get(p)?.inspectComponents(scanner, expected: 4)
            }
            CGPDFOperatorTableSetCallback(table, "cs") { _, p in
                Scan.get(p)?.colored = true
            }
            for op in ["sc", "scn"] {
                CGPDFOperatorTableSetCallback(table, op) { scanner, p in
                    Scan.get(p)?.inspectComponents(scanner)
                }
            }
        }

        func trackMixedPaint() {
            coverage = PDFPaintCoverage()
            for op in ["Tj", "'", "\""] {
                CGPDFOperatorTableSetCallback(table, op) { scanner, p in
                    guard let state = Scan.get(p) else { return }
                    state.coverage?.beginText(scanner, array: false, colored: state.colored, nearWhite: state.nearWhite)
                }
            }
            CGPDFOperatorTableSetCallback(table, "TJ") { scanner, p in
                guard let state = Scan.get(p) else { return }
                state.coverage?.beginText(scanner, array: true, colored: state.colored, nearWhite: state.nearWhite)
            }
            CGPDFOperatorTableSetCallback(table, "cm") { scanner, p in
                guard let map = Scan.get(p)?.coverage, let v = map.operands(scanner, 6) else { return }
                map.matrix(v[0], v[1], v[2], v[3], v[4], v[5])
            }
            CGPDFOperatorTableSetCallback(table, "w") { scanner, p in
                guard let map = Scan.get(p)?.coverage, let v = map.operands(scanner, 1) else { return }
                map.lineWidth(v[0])
            }
            CGPDFOperatorTableSetCallback(table, "m") { s, p in Scan.get(p)?.coverage?.append(s, count: 2, move: true) }
            CGPDFOperatorTableSetCallback(table, "l") { s, p in Scan.get(p)?.coverage?.append(s, count: 2) }
            CGPDFOperatorTableSetCallback(table, "h") { _, p in Scan.get(p)?.coverage?.closePath() }
            for op in ["v", "y"] {
                CGPDFOperatorTableSetCallback(table, op) { s, p in Scan.get(p)?.coverage?.append(s, count: 4) }
            }
            CGPDFOperatorTableSetCallback(table, "c") { s, p in Scan.get(p)?.coverage?.append(s, count: 6) }
            CGPDFOperatorTableSetCallback(table, "re") { s, p in
                Scan.get(p)?.coverage?.append(s, count: 4, isRectangle: true)
            }
            for op in ["W", "W*"] {
                CGPDFOperatorTableSetCallback(table, op) { _, p in Scan.get(p)?.coverage?.clip() }
            }
            CGPDFOperatorTableSetCallback(table, "n") { _, p in Scan.get(p)?.coverage?.clear() }
            for op in ["f", "F", "f*"] {
                CGPDFOperatorTableSetCallback(table, op) { _, p in Scan.get(p)?.coverage?.finish(fill: true, stroke: false) }
            }
            CGPDFOperatorTableSetCallback(table, "S") { _, p in
                Scan.get(p)?.coverage?.finish(fill: false, stroke: true)
            }
            CGPDFOperatorTableSetCallback(table, "s") { _, p in
                guard let map = Scan.get(p)?.coverage else { return }
                map.closePath()
                map.finish(fill: false, stroke: true)
            }
            for op in ["B", "b", "B*", "b*"] {
                CGPDFOperatorTableSetCallback(table, op) { _, p in Scan.get(p)?.coverage?.finish(fill: true, stroke: true) }
            }
            for op in ["BI", "ID", "EI", "sh"] {
                CGPDFOperatorTableSetCallback(table, op) { _, p in Scan.get(p)?.coverage?.unknownPaint() }
            }
        }

        func inspect(_ content: CGPDFContentStreamRef) {
            guard safe, !Task.isCancelled, depth < 8, remaining > 0 else { safe = false; return }
            depth += 1
            remaining -= 1
            let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
            defer {
                CGPDFScannerRelease(scanner)
                depth -= 1
            }
            if !CGPDFScannerScan(scanner) { safe = false }
        }

        private func resource(_ scanner: CGPDFScannerRef, category: String) -> CGPDFObjectRef? {
            var name: UnsafePointer<CChar>?
            guard safe, CGPDFScannerPopName(scanner, &name), let name else { return nil }
            return CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), category, name)
        }

        func scale(_ scanner: CGPDFScannerRef) {
            guard safe else { return }
            var a: CGPDFReal = 0, b: CGPDFReal = 0, c: CGPDFReal = 0, d: CGPDFReal = 0, translation: CGPDFReal = 0
            guard CGPDFScannerPopNumber(scanner, &translation), CGPDFScannerPopNumber(scanner, &translation),
                  CGPDFScannerPopNumber(scanner, &d), CGPDFScannerPopNumber(scanner, &c),
                  CGPDFScannerPopNumber(scanner, &b), CGPDFScannerPopNumber(scanner, &a)
            else { safe = false; return }
            scaleArea *= abs(a * d - b * c)
            if !scaleArea.isFinite || scaleArea == 0 { safe = false }
        }

        func inspectComponents(_ scanner: CGPDFScannerRef, expected: Int? = nil) {
            // Quartz commonly writes "/Cs1 cs ... scn" instead of "rg".
            // Pop at most five operands. Unknown patterns use rendered OCR.
            var value: CGPDFReal = 0
            var count = 0, low: CGPDFReal = 1, high: CGPDFReal = 0
            colored = true
            while count < (expected ?? 5), CGPDFScannerPopNumber(scanner, &value) {
                guard value.isFinite else { nearWhite = true; return }
                count += 1
                low = min(low, value)
                high = max(high, value)
            }
            if let expected, count != expected { nearWhite = true; return }
            switch count {
            case 1, 3:
                nearWhite = low > 0.97
                colored = high > 0
            case 4: nearWhite = high < 0.03
            default: nearWhite = true
            }
        }

        func inspectGraphicsState(_ scanner: CGPDFScannerRef) {
            var entry: CGPDFDictionaryRef?
            guard let object = resource(scanner, category: "ExtGState"),
                  CGPDFObjectGetValue(object, .dictionary, &entry), let entry else { safe = false; return }
            for key in ["ca", "CA"] {
                var opacity: CGPDFReal = 1
                if CGPDFDictionaryGetNumber(entry, key, &opacity), !opacity.isFinite || opacity < 0.05 { safe = false }
            }
            var mask: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(entry, "SMask", &mask) { safe = false }
            var width: CGPDFReal = 0
            if CGPDFDictionaryGetNumber(entry, "LW", &width) { coverage?.lineWidth(CGFloat(width)) }
        }

        func inspectObject(_ scanner: CGPDFScannerRef) {
            var stream: CGPDFStreamRef?
            var type: UnsafePointer<CChar>?
            guard let object = resource(scanner, category: "XObject"),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dict, "Subtype", &type), let type else { safe = false; return }
            guard String(cString: type) == "Form" else {
                if let coverage {
                    if String(cString: type) == "Image" { coverage.image() } else { safe = false }
                    return
                }
                // hasText is only set by the strict, text-only scanner.
                if hasText { safe = false }
                else { imageArea += scaleArea }
                return
            }
            let priorInk = nearWhite
            let priorColor = colored
            let priorStack = inks
            let priorScale = scaleArea
            coverage?.save()
            defer {
                coverage?.restore()
                nearWhite = priorInk; colored = priorColor; inks = priorStack; scaleArea = priorScale
            }
            var matrix: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(dict, "Matrix", &matrix), let matrix {
                var a: CGPDFReal = 0, b: CGPDFReal = 0, c: CGPDFReal = 0, d: CGPDFReal = 0
                guard CGPDFArrayGetNumber(matrix, 0, &a), CGPDFArrayGetNumber(matrix, 1, &b),
                      CGPDFArrayGetNumber(matrix, 2, &c), CGPDFArrayGetNumber(matrix, 3, &d)
                else { safe = false; return }
                scaleArea *= abs(a * d - b * c)
                if let coverage {
                    var x: CGPDFReal = 0, y: CGPDFReal = 0
                    guard CGPDFArrayGetNumber(matrix, 4, &x), CGPDFArrayGetNumber(matrix, 5, &y)
                    else { safe = false; return }
                    coverage.matrix(CGFloat(a), CGFloat(b), CGFloat(c), CGFloat(d), CGFloat(x), CGFloat(y))
                }
            }
            var resources: CGPDFDictionaryRef?
            // With no local resource dictionary, use the enclosing stream's
            // resource lookup for any named objects that the form draws.
            let hasResources = CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
            let content = CGPDFContentStreamCreateWithStream(stream, hasResources ? (resources ?? dict) : dict,
                                                             CGPDFScannerGetContentStream(scanner))
            defer { CGPDFContentStreamRelease(content) }
            inspect(content)
        }
    }
}
#endif
