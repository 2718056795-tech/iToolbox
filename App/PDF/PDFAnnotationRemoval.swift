import PDFKit

/// Replaying the base page removes all appearances. A subtype by itself
/// cannot establish that the removed appearance had nothing underneath it.
enum PDFAnnotationRemoval {
    static func canRemove(from page: PDFPage) throws -> Bool {
        if try PDFTextVisibility.isUncovered(page) { return true }
        guard let ref = page.pageRef, let dictionary = ref.dictionary else { return false }
        var annotations: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &annotations), let annotations else { return false }
        let count = CGPDFArrayGetCount(annotations)
        // Fail closed on items that PDFKit could not decode. Keep a bounded
        // per-page raster budget, even for very large or repeated rectangles.
        guard count > 0, count <= 128, count == page.annotations.count else { return false }
        var pixels = 12_000_000
        for index in 0..<count {
            try Task.checkCancellation()
            var entry: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(annotations, index, &entry), let entry else { return false }
            if PDFTextVisibility.isPlainLink(entry) { continue }
            guard let rect = removableBounds(entry), ref.getBoxRect(.mediaBox).contains(rect),
                  ref.getBoxRect(.cropBox).contains(rect) else { return false }
            let check = rect.insetBy(dx: -1, dy: -1)
            guard page.selection(for: check)?.string?.contains(where: { !$0.isWhitespace }) != true,
                  blankBase(ref, rect: check, remaining: &pixels) else { return false }
        }
        return true
    }

    private static func removableBounds(_ entry: CGPDFDictionaryRef) -> CGRect? {
        var kind: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(entry, "Subtype", &kind), let kind else { return nil }
        switch String(cString: kind) {
        case "Ink": break
        case "Widget":
            // Never discard a signature, even on otherwise blank paper.
            var field: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(entry, "FT", &field), let field,
                  String(cString: field) == "Tx" else { return nil }
        default: return nil
        }
        var rect: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(entry, "Rect", &rect), let rect, CGPDFArrayGetCount(rect) == 4 else { return nil }
        var c = [CGPDFReal](repeating: 0, count: 4)
        for i in 0..<4 {
            guard CGPDFArrayGetNumber(rect, i, &c[i]), c[i].isFinite, abs(c[i]) <= 30_000 else { return nil }
        }
        guard c[2] > c[0], c[3] > c[1] else { return nil }
        return CGRect(x: c[0], y: c[1], width: c[2] - c[0], height: c[3] - c[1])
    }

    private static func blankBase(_ page: CGPDFPage, rect: CGRect, remaining: inout Int) -> Bool {
        // /Rect and drawPDFPage both use the original, unrotated PDF space.
        let scale: CGFloat = 4
        let width = Int(ceil(rect.width * scale)), height = Int(ceil(rect.height * scale))
        guard width > 0, height > 0, max(width, height) <= 8192, width * height <= remaining else { return false }
        remaining -= width * height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.saveGState()
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.restoreGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        context.drawPDFPage(page)
        guard let bytes = context.data else { return false }
        return withExtendedLifetime(context) {
            UnsafeRawBufferPointer(start: bytes, count: width * height * 4).allSatisfy { $0 == 255 }
        }
    }
}
