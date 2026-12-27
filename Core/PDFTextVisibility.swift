#if canImport(PDFKit)
import PDFKit

/// Apply the same checks to document search and export. Metadata, bookmarks,
/// annotation bodies and words outside the visible crop are not search text.
enum PDFTextVisibility {
    static func mayIndex(_ page: PDFPage) throws -> Bool {
        guard try isUncovered(page), page.bounds(for: .cropBox) == page.bounds(for: .mediaBox) else { return false }
        return try useNativeText(page, checkingPaint: true)
    }

    /// Zero selectable characters is not proof of a scan. A page can contain
    /// outlined type, fine rules or a stamp drawn on top of a photograph.
    /// Reserve whole-page JPEG recompression for confirmed image streams.
    static func permitsRasterCompression(_ page: PDFPage, imageEdge: (Int) -> Void = { _ in }) throws -> Bool {
        try Task.checkCancellation()
        guard try isUncovered(page), page.numberOfCharacters == 0, page.annotations.isEmpty,
              page.rotation == 0, page.bounds(for: .cropBox) == page.bounds(for: .mediaBox),
              let ref = page.pageRef, let table = CGPDFOperatorTableCreate() else { return false }
        defer { CGPDFOperatorTableRelease(table) }
        let state = Scan(table: table, checkingPaint: true)
        let scan = CompressionScan(table: table, bounds: ref.getBoxRect(.mediaBox)) { scanner in
            state.inspectGraphicsState(scanner)
            return state.safe
        }
        guard let edge = try scan.imageEdge(on: ref) else { return false }
        imageEdge(edge)
        return true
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

    /// Mixed export may recover visible words after a clip proof fails, but
    /// only when every text run uses ordinary fill, opacity and blending.
    /// Invisible rendering modes, soft masks and form appearances stay out.
    static func usesOrdinaryInk(_ page: PDFPage) throws -> Bool {
        try Task.checkCancellation()
        guard let ref = page.pageRef, let table = CGPDFOperatorTableCreate() else { return false }
        defer { CGPDFOperatorTableRelease(table) }
        var object: CGPDFObjectRef?
        if let root = ref.document?.catalog, CGPDFDictionaryGetObject(root, "OCProperties", &object) {
            return false
        }
        let state = Scan(table: table, checkingPaint: false)
        CGPDFOperatorTableSetCallback(table, "Tr") { scanner, info in
            guard let state = Scan.get(info) else { return }
            var mode: CGPDFInteger = 0
            if !CGPDFScannerPopInteger(scanner, &mode) || mode != 0 { state.safe = false }
        }
        CGPDFOperatorTableSetCallback(table, "gs") { scanner, info in
            Scan.get(info)?.inspectGraphicsState(scanner)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            guard let state = Scan.get(info), state.safe else { return }
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name,
                  let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "XObject", name)
            else { state.safe = false; return }
            var stream: CGPDFStreamRef?
            var type: UnsafePointer<CChar>?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dict, "Subtype", &type), let type,
                  String(cString: type) == "Image" else { state.safe = false; return }
        }
        let content = CGPDFContentStreamCreateWithPage(ref)
        defer { CGPDFContentStreamRelease(content) }
        state.inspect(content)
        try Task.checkCancellation()
        return state.safe
    }

    /// Native words on a page containing invisible text can be stale OCR or
    /// unrelated to the visible ink. Keep just the rendered page for mixed
    /// documents, or recognize the rendered pixels for explicit text output.
    static func useNativeText(_ page: PDFPage, checkingPaint: Bool = false,
                              confirmUnmappedClips: () throws -> Bool = { false }) throws -> Bool {
        try scanText(page, checkingPaint: checkingPaint) { _ in
            if checkingPaint { return false }
            return try confirmUnmappedClips()
        }
    }

    /// The unclipped control still contains the original backgrounds. Do
    /// not recurse into another comparison for those. An unresolved clip in
    /// the control remains fatal, and independent glyph evidence is mandatory.
    static func verifyInkControl(_ page: PDFPage, verify: () throws -> Bool) throws -> Bool {
        guard try scanText(page, checkingPaint: false, confirm: { $0 == .ink }) else { return false }
        return try verify()
    }

    private static func scanText(_ page: PDFPage, checkingPaint: Bool,
                                 confirm: (PDFPaintCoverage.Proof) throws -> Bool) throws -> Bool {
        try Task.checkCancellation()
        guard let ref = page.pageRef, let table = CGPDFOperatorTableCreate() else { return false }
        defer { CGPDFOperatorTableRelease(table) }
        var object: CGPDFObjectRef?
        if let root = ref.document?.catalog, CGPDFDictionaryGetObject(root, "OCProperties", &object) {
            return false
        }
        let state = Scan(table: table, checkingPaint: checkingPaint)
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
        state.trackPaint()
        let content = CGPDFContentStreamCreateWithPage(ref)
        defer { CGPDFContentStreamRelease(content) }
        state.inspect(content)
        try Task.checkCancellation()
        guard state.safe, try state.coverage.permits(page, confirm: confirm) else { return false }
        let view = ref.getBoxRect(.cropBox).intersection(ref.getBoxRect(.mediaBox))
        if checkingPaint && state.coverage.printedText {
            // A native folio or running header is not a transcript of a scan.
            // Sample placement area rather than embedded image resolution.
            guard state.imageArea < view.width * view.height * 0.20 else { return false }
        }
        if state.coverage.needsContrast || (state.needsContrast && state.coverage.printedText) {
            return try contrast(page, ref: ref, view: view, exclusions: state.coverage.exclusions)
        }
        return true
    }

    /// A clip or same-colour background can make native text fully invisible.
    /// In those cases, test the actual raster behind the glyphs. An ambiguous
    /// result never publishes the source string. OCR reads only visible pixels.
    private static func contrast(_ page: PDFPage, ref: CGPDFPage, view: CGRect,
                                 exclusions: [Int: CGRect]) throws -> Bool {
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
            budget -= Int(pos.width) * Int(pos.height)
            guard budget >= 0,
                  PDFPaintBackdrop.hasContrast(data, width: w, height: h, in: pos,
                                               excluding: exclusions[offset]?.applying(map)) else { return false }
        }
        return true
    }

    private final class Scan {
        let table: CGPDFOperatorTableRef
        var safe = true
        var nearWhite = false
        var colored = false
        var inks: [(Bool, Bool)] = []
        var imageArea: CGFloat = 0
        var needsContrast = false
        let checkingPaint: Bool
        let coverage = PDFPaintCoverage()
        private var depth = 0
        private var remaining = 256

        init(table: CGPDFOperatorTableRef, checkingPaint: Bool) {
            self.table = table
            self.checkingPaint = checkingPaint
        }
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
                state.inks.append((state.nearWhite, state.colored))
                state.coverage.save()
            }
            CGPDFOperatorTableSetCallback(table, "Q") { _, p in
                guard let state = Scan.get(p), state.safe else { return }
                guard let ink = state.inks.popLast() else { state.safe = false; return }
                (state.nearWhite, state.colored) = ink
                state.coverage.restore()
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
                guard let state = Scan.get(p) else { return }
                state.colored = true
                state.coverage.setSolidFill(false)
            }
            for op in ["sc", "scn"] {
                CGPDFOperatorTableSetCallback(table, op) { scanner, p in
                    Scan.get(p)?.inspectComponents(scanner)
                }
            }
        }

        private func showText(_ scanner: CGPDFScannerRef, array: Bool) {
            guard safe else { return }
            if checkingPaint && nearWhite { safe = false; return }
            coverage.beginText(scanner, array: array, colored: colored, nearWhite: nearWhite)
        }

        // Word can independently check patches against the final artwork.
        // Search and plain text must still reject *any* paint after text.
        private func paint(fill: Bool, stroke: Bool) {
            if checkingPaint {
                if coverage.printedText { safe = false }
                needsContrast = true
            }
            coverage.finish(fill: fill, stroke: stroke)
        }

        func trackPaint() {
            CGPDFOperatorTableSetCallback(table, "Tf") { scanner, p in
                guard let state = Scan.get(p) else { return }
                state.coverage.setASCIIFont(state.hasASCIIEncoding(scanner))
            }
            for op in ["Tj", "'", "\""] {
                CGPDFOperatorTableSetCallback(table, op) { scanner, p in
                    Scan.get(p)?.showText(scanner, array: false)
                }
            }
            CGPDFOperatorTableSetCallback(table, "TJ") { scanner, p in
                Scan.get(p)?.showText(scanner, array: true)
            }
            CGPDFOperatorTableSetCallback(table, "cm") { scanner, p in
                guard let map = Scan.get(p)?.coverage, let v = map.operands(scanner, 6) else { return }
                map.matrix(v[0], v[1], v[2], v[3], v[4], v[5])
            }
            CGPDFOperatorTableSetCallback(table, "w") { scanner, p in
                guard let map = Scan.get(p)?.coverage, let v = map.operands(scanner, 1) else { return }
                map.lineWidth(v[0])
            }
            CGPDFOperatorTableSetCallback(table, "m") { s, p in Scan.get(p)?.coverage.append(s, count: 2, move: true) }
            CGPDFOperatorTableSetCallback(table, "l") { s, p in Scan.get(p)?.coverage.append(s, count: 2) }
            CGPDFOperatorTableSetCallback(table, "h") { _, p in Scan.get(p)?.coverage.closePath() }
            for op in ["v", "y"] {
                CGPDFOperatorTableSetCallback(table, op) { s, p in Scan.get(p)?.coverage.append(s, count: 4) }
            }
            CGPDFOperatorTableSetCallback(table, "c") { s, p in Scan.get(p)?.coverage.append(s, count: 6) }
            CGPDFOperatorTableSetCallback(table, "re") { s, p in
                Scan.get(p)?.coverage.append(s, count: 4, isRectangle: true)
            }
            CGPDFOperatorTableSetCallback(table, "W") { _, p in
                guard let state = Scan.get(p) else { return }
                if state.checkingPaint { state.needsContrast = true }
                state.coverage.clip()
            }
            CGPDFOperatorTableSetCallback(table, "W*") { _, p in
                guard let state = Scan.get(p) else { return }
                if state.checkingPaint { state.safe = false }
                state.coverage.clip()
            }
            CGPDFOperatorTableSetCallback(table, "n") { _, p in Scan.get(p)?.coverage.clear() }
            for op in ["f", "F", "f*"] {
                CGPDFOperatorTableSetCallback(table, op) { _, p in Scan.get(p)?.paint(fill: true, stroke: false) }
            }
            CGPDFOperatorTableSetCallback(table, "S") { _, p in
                Scan.get(p)?.paint(fill: false, stroke: true)
            }
            CGPDFOperatorTableSetCallback(table, "s") { _, p in
                guard let state = Scan.get(p) else { return }
                state.coverage.closePath()
                state.paint(fill: false, stroke: true)
            }
            for op in ["B", "b", "B*", "b*"] {
                CGPDFOperatorTableSetCallback(table, op) { _, p in Scan.get(p)?.paint(fill: true, stroke: true) }
            }
            for op in ["BI", "ID", "EI"] {
                CGPDFOperatorTableSetCallback(table, op) { _, p in
                    guard let state = Scan.get(p) else { return }
                    state.imageArea = .infinity
                    state.coverage.unknownPaint()
                }
            }
            CGPDFOperatorTableSetCallback(table, "sh") { _, p in
                guard let state = Scan.get(p) else { return }
                if state.checkingPaint { state.needsContrast = true }
                state.coverage.unknownPaint()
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
            if !CGPDFScannerScan(scanner) || !inks.isEmpty || coverage.hasOpenPath { safe = false }
        }

        private func resource(_ scanner: CGPDFScannerRef, category: String) -> CGPDFObjectRef? {
            var name: UnsafePointer<CChar>?
            guard safe, CGPDFScannerPopName(scanner, &name), let name else { return nil }
            return CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), category, name)
        }

        // A CID or remapped byte can happen to spell an unrelated visible
        // word. Only use the ASCII shortcut for known simple encodings.
        private func hasASCIIEncoding(_ scanner: CGPDFScannerRef) -> Bool {
            var size: CGPDFReal = 0
            var font: CGPDFDictionaryRef?
            var entry: CGPDFObjectRef?
            guard CGPDFScannerPopNumber(scanner, &size), size.isFinite,
                  let object = resource(scanner, category: "Font"),
                  CGPDFObjectGetValue(object, .dictionary, &font), let font,
                  !CGPDFDictionaryGetObject(font, "ToUnicode", &entry) else { return false }
            func name(_ key: String) -> String? {
                var value: UnsafePointer<CChar>?
                guard CGPDFDictionaryGetName(font, key, &value), let value else { return nil }
                return String(cString: value)
            }
            guard let subtype = name("Subtype"), subtype == "TrueType" || subtype == "Type1" else { return false }
            if CGPDFDictionaryGetObject(font, "Encoding", &entry) {
                return name("Encoding") == "WinAnsiEncoding" || name("Encoding") == "MacRomanEncoding"
            }
            guard subtype == "Type1", let base = name("BaseFont"),
                  !CGPDFDictionaryGetObject(font, "FontDescriptor", &entry) else { return false }
            return ["Helvetica", "Courier", "Times"].contains { base == $0 || base.hasPrefix($0 + "-") }
        }

        func inspectComponents(_ scanner: CGPDFScannerRef, expected: Int? = nil) {
            // Quartz commonly writes "/Cs1 cs ... scn" instead of "rg".
            // A tiling pattern ends in a name rather than a number. Its
            // rectangle alone says nothing about the uniformity of the fill.
            coverage.setSolidFill(false)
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
            coverage.setSolidFill(count > 0)
            switch count {
            case 1, 3:
                nearWhite = low > 0.97
                colored = high > 0
            case 4: nearWhite = high < 0.03
            default: nearWhite = true
            }
        }

        // Lighten can leave black text entirely invisible over an opaque
        // backdrop, even when removing its clip changes no pixels. Compatible
        // is the legacy synonym for Normal. For a fallback list, require
        // every choice to be normal regardless of renderer support or order.
        private func usesNormalBlend(_ entry: CGPDFDictionaryRef) -> Bool {
            var object: CGPDFObjectRef?
            guard CGPDFDictionaryGetObject(entry, "BM", &object) else { return true }
            func normal(_ name: UnsafePointer<CChar>?) -> Bool {
                guard let name else { return false }
                let mode = String(cString: name)
                return mode == "Normal" || mode == "Compatible"
            }
            var name: UnsafePointer<CChar>?
            if CGPDFDictionaryGetName(entry, "BM", &name) { return normal(name) }
            var list: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(entry, "BM", &list), let list,
                  (1...32).contains(CGPDFArrayGetCount(list)) else { return false }
            for i in 0..<CGPDFArrayGetCount(list) {
                guard CGPDFArrayGetName(list, i, &name), normal(name) else { return false }
            }
            return true
        }

        func inspectGraphicsState(_ scanner: CGPDFScannerRef) {
            var entry: CGPDFDictionaryRef?
            guard let object = resource(scanner, category: "ExtGState"),
                  CGPDFObjectGetValue(object, .dictionary, &entry), let entry,
                  usesNormalBlend(entry) else { safe = false; return }
            var font: CGPDFObjectRef?
            if CGPDFDictionaryGetObject(entry, "Font", &font) { coverage.setASCIIFont(false) }
            for key in ["ca", "CA"] {
                var opacity: CGPDFReal = 1
                if CGPDFDictionaryGetNumber(entry, key, &opacity), !opacity.isFinite || opacity < 0.05 { safe = false }
            }
            var mask: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(entry, "SMask", &mask) { safe = false }
            var width: CGPDFReal = 0
            if CGPDFDictionaryGetNumber(entry, "LW", &width) { coverage.lineWidth(CGFloat(width)) }
        }

        func inspectObject(_ scanner: CGPDFScannerRef) {
            var stream: CGPDFStreamRef?
            var type: UnsafePointer<CChar>?
            guard let object = resource(scanner, category: "XObject"),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dict, "Subtype", &type), let type else { safe = false; return }
            guard String(cString: type) == "Form" else {
                guard String(cString: type) == "Image" else { safe = false; return }
                if checkingPaint {
                    if coverage.printedText { safe = false }
                    else { imageArea += coverage.scaleArea }
                }
                coverage.image()
                return
            }
            guard !coverage.hasOpenPath else { safe = false; return }
            let priorInk = nearWhite
            let priorColor = colored
            let priorStack = inks
            // A malformed Q in a form must not pop its implicit save or the
            // enclosing stream's clip. Each stream balances its own q/Q.
            inks = []
            coverage.save()
            defer {
                coverage.restore()
                nearWhite = priorInk; colored = priorColor; inks = priorStack
            }
            func numbers(_ key: String, count: Int) -> [CGFloat]? {
                var array: CGPDFArrayRef?
                guard CGPDFDictionaryGetArray(dict, key, &array), let array,
                      CGPDFArrayGetCount(array) == count else { return nil }
                var result = [CGFloat]()
                for i in 0..<count {
                    var value: CGPDFReal = 0
                    guard CGPDFArrayGetNumber(array, i, &value), value.isFinite else { return nil }
                    result.append(CGFloat(value))
                }
                return result
            }
            var entry: CGPDFObjectRef?
            if CGPDFDictionaryGetObject(dict, "Matrix", &entry) {
                guard let m = numbers("Matrix", count: 6) else { safe = false; return }
                coverage.matrix(m[0], m[1], m[2], m[3], m[4], m[5])
            }
            guard let box = numbers("BBox", count: 4) else { safe = false; return }
            coverage.clipForm(to: CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1]))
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
