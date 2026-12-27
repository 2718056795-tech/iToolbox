#if canImport(PDFKit)
import PDFKit

/// Apply the same checks to document search and export. Metadata, bookmarks,
/// annotation bodies and words outside the visible crop are not search text.
enum PDFTextVisibility {
    static func mayIndex(_ page: PDFPage) throws -> Bool {
        guard try isUncovered(page), page.bounds(for: .cropBox) == page.bounds(for: .mediaBox) else { return false }
        return try useNativeText(page, checkingPaint: true)
    }

    static func isUncovered(_ page: PDFPage) throws -> Bool {
        guard let dictionary = page.pageRef?.dictionary else { return false }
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
            if !CGPDFScannerPopInteger(scanner, &mode) || !(0...2).contains(mode) { state.safe = false }
        }
        CGPDFOperatorTableSetCallback(table, "gs") { scanner, info in
            Scan.get(info)?.inspectGraphicsState(scanner)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            Scan.get(info)?.inspectObject(scanner)
        }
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
            CGPDFOperatorTableSetCallback(table, "q") { _, info in
                guard let state = Scan.get(info), state.safe else { return }
                guard state.inks.count < 256 else { state.safe = false; return }
                state.inks.append(state.nearWhite)
            }
            CGPDFOperatorTableSetCallback(table, "Q") { _, info in
                guard let state = Scan.get(info), state.safe else { return }
                guard let ink = state.inks.popLast() else { state.safe = false; return }
                state.nearWhite = ink
            }
            CGPDFOperatorTableSetCallback(table, "g") { scanner, info in
                var gray: CGPDFReal = 0
                Scan.get(info)?.nearWhite = !CGPDFScannerPopNumber(scanner, &gray) || gray > 0.97
            }
            CGPDFOperatorTableSetCallback(table, "rg") { scanner, info in
                var r: CGPDFReal = 0, g: CGPDFReal = 0, b: CGPDFReal = 0
                Scan.get(info)?.nearWhite = !CGPDFScannerPopNumber(scanner, &b)
                    || !CGPDFScannerPopNumber(scanner, &g) || !CGPDFScannerPopNumber(scanner, &r)
                    || min(r, g, b) > 0.97
            }
            CGPDFOperatorTableSetCallback(table, "k") { scanner, info in
                var c: CGPDFReal = 0, m: CGPDFReal = 0, y: CGPDFReal = 0, k: CGPDFReal = 0
                Scan.get(info)?.nearWhite = !CGPDFScannerPopNumber(scanner, &k)
                    || !CGPDFScannerPopNumber(scanner, &y) || !CGPDFScannerPopNumber(scanner, &m)
                    || !CGPDFScannerPopNumber(scanner, &c) || max(c, m, y, k) < 0.03
            }
            for op in ["sc", "scn"] {
                CGPDFOperatorTableSetCallback(table, op) { scanner, info in
                    Scan.get(info)?.inspectComponents(scanner)
                }
            }
            for op in ["f", "f*", "F", "B", "B*", "b", "b*", "S", "s", "sh", "BI", "ID", "EI"] {
                CGPDFOperatorTableSetCallback(table, op) { _, info in
                    guard let state = Scan.get(info), state.hasText else { return }
                    state.safe = false
                }
            }
        }
        let content = CGPDFContentStreamCreateWithPage(ref)
        defer { CGPDFContentStreamRelease(content) }
        state.inspect(content)
        try Task.checkCancellation()
        return state.safe
    }

    private final class Scan {
        let table: CGPDFOperatorTableRef
        var safe = true
        var nearWhite = false
        var inks: [Bool] = []
        var hasText = false
        private var depth = 0
        private var remaining = 256

        init(table: CGPDFOperatorTableRef) { self.table = table }
        static func get(_ pointer: UnsafeMutableRawPointer?) -> Scan? {
            pointer.map { Unmanaged<Scan>.fromOpaque($0).takeUnretainedValue() }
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

        func inspectComponents(_ scanner: CGPDFScannerRef) {
            // Quartz commonly writes "/Cs1 cs ... scn" instead of "rg".
            // Pop at most five operands. Unknown patterns use rendered OCR.
            var value: CGPDFReal = 0
            var count = 0, low: CGPDFReal = 1, high: CGPDFReal = 0
            while count < 5, CGPDFScannerPopNumber(scanner, &value) {
                guard value.isFinite else { nearWhite = true; return }
                count += 1
                low = min(low, value)
                high = max(high, value)
            }
            switch count {
            case 1, 3: nearWhite = low > 0.97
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
        }

        func inspectObject(_ scanner: CGPDFScannerRef) {
            var stream: CGPDFStreamRef?
            var type: UnsafePointer<CChar>?
            guard let object = resource(scanner, category: "XObject"),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dict, "Subtype", &type), let type else { safe = false; return }
            guard String(cString: type) == "Form" else {
                // hasText is only set by the strict, text-only scanner.
                if hasText { safe = false }
                return
            }
            let priorInk = nearWhite
            let priorStack = inks
            defer { nearWhite = priorInk; inks = priorStack }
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
