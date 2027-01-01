#if canImport(PDFKit)
import PDFKit

/// Prove that a page is one large, unobscured image. A stamp, an inset
/// receipt and a barcode cut out of a solid image are not full-page scans.
/// Inspect placement and pixel dimensions without decoding the image.
final class CompressionScan {
    private struct Placement {
        var transform = CGAffineTransform.identity
        var clip: CGRect
    }
    private let table: CGPDFOperatorTableRef
    private let bounds: CGRect
    private let acceptsState: (CGPDFScannerRef) -> Bool
    private var placement: Placement
    private var stack = [Placement]()
    private var rectangle: CGRect?
    private var clipping = false
    private var edge: Int?
    private var safe = true
    private var depth = 0
    private var remaining = 256

    init(table: CGPDFOperatorTableRef, bounds: CGRect, acceptsState: @escaping (CGPDFScannerRef) -> Bool) {
        self.table = table
        self.bounds = bounds
        self.acceptsState = acceptsState
        placement = Placement(clip: bounds)
    }

    func imageEdge(on page: CGPDFPage) throws -> Int? {
        for op in ["BT", "Tj", "TJ", "'", "\"", "S", "s", "f", "F", "f*", "B", "B*", "b", "b*",
                   "sh", "BI", "ID", "EI", "m", "l", "c", "v", "y"] {
            CGPDFOperatorTableSetCallback(table, op) { _, info in CompressionScan.get(info)?.safe = false }
        }
        CGPDFOperatorTableSetCallback(table, "gs") { scanner, info in
            guard let scan = CompressionScan.get(info), scan.safe else { return }
            if !scan.acceptsState(scanner) { scan.safe = false }
        }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            guard let scan = CompressionScan.get(info) else { return }
            guard scan.stack.count < 256 else { scan.safe = false; return }
            scan.stack.append(scan.placement)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            guard let scan = CompressionScan.get(info) else { return }
            guard let prior = scan.stack.popLast() else { scan.safe = false; return }
            scan.placement = prior
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let scan = CompressionScan.get(info), let values = scan.operands(scanner, 6) else { return }
            scan.transform(values)
        }
        CGPDFOperatorTableSetCallback(table, "re") { scanner, info in
            guard let scan = CompressionScan.get(info), let v = scan.operands(scanner, 4) else { return }
            // More than one subpath may cut holes or form vector lettering.
            guard scan.rectangle == nil else { scan.safe = false; return }
            scan.rectangle = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
                .standardized.applying(scan.placement.transform)
        }
        for op in ["W", "W*"] {
            CGPDFOperatorTableSetCallback(table, op) { _, info in
                guard let scan = CompressionScan.get(info) else { return }
                guard scan.rectangle != nil, !scan.clipping else { scan.safe = false; return }
                scan.clipping = true
            }
        }
        CGPDFOperatorTableSetCallback(table, "n") { _, info in
            guard let scan = CompressionScan.get(info) else { return }
            if scan.clipping, let box = scan.rectangle { scan.placement.clip = scan.placement.clip.intersection(box) }
            scan.rectangle = nil
            scan.clipping = false
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            CompressionScan.get(info)?.object(scanner)
        }
        let content = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(content) }
        inspect(content)
        try Task.checkCancellation()
        return safe ? edge : nil
    }

    private static func get(_ info: UnsafeMutableRawPointer?) -> CompressionScan? {
        info.map { Unmanaged<CompressionScan>.fromOpaque($0).takeUnretainedValue() }
    }

    private func inspect(_ content: CGPDFContentStreamRef) {
        guard safe, !Task.isCancelled, depth < 8, remaining > 0 else { safe = false; return }
        remaining -= 1
        depth += 1
        let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner); depth -= 1 }
        if !CGPDFScannerScan(scanner) || !stack.isEmpty || rectangle != nil || clipping { safe = false }
    }

    private func operands(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
        guard safe else { return nil }
        var values = [CGFloat](repeating: 0, count: count)
        for i in values.indices.reversed() {
            var value: CGPDFReal = 0
            guard CGPDFScannerPopNumber(scanner, &value), value.isFinite else { safe = false; return nil }
            values[i] = CGFloat(value)
        }
        return values
    }

    private func transform(_ m: [CGFloat]) {
        let t = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5])
            .concatenating(placement.transform)
        guard [t.a, t.b, t.c, t.d, t.tx, t.ty].allSatisfy(\.isFinite),
              (t.b == 0 && t.c == 0) || (t.a == 0 && t.d == 0) else { safe = false; return }
        placement.transform = t
    }

    private func object(_ scanner: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        var stream: CGPDFStreamRef?
        var type: UnsafePointer<CChar>?
        let content = CGPDFScannerGetContentStream(scanner)
        guard safe, edge == nil, rectangle == nil, !Task.isCancelled,
              CGPDFScannerPopName(scanner, &name), let name,
              let obj = CGPDFContentStreamGetResource(content, "XObject", name),
              CGPDFObjectGetValue(obj, .stream, &stream), let stream,
              let dict = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetName(dict, "Subtype", &type), let type else { safe = false; return }
        var entry: CGPDFObjectRef?
        if String(cString: type) == "Image" {
            let image = CGRect(x: 0, y: 0, width: 1, height: 1).applying(placement.transform)
            var width: CGPDFInteger = 0, height: CGPDFInteger = 0
            guard CompressionPolicy.coversPage(image, page: bounds, clip: placement.clip),
                  !CGPDFDictionaryGetObject(dict, "ImageMask", &entry),
                  !CGPDFDictionaryGetObject(dict, "SMask", &entry),
                  !CGPDFDictionaryGetObject(dict, "Mask", &entry),
                  CGPDFDictionaryGetInteger(dict, "Width", &width), width > 0,
                  CGPDFDictionaryGetInteger(dict, "Height", &height), height > 0 else { safe = false; return }
            edge = max(Int(width), Int(height))
            return
        }
        // A Form has its own graphics stack, matrix, resources and implicit
        // clip. It may contain the sole scan but never additional artwork.
        func numbers(_ key: String, _ count: Int) -> [CGFloat]? {
            var array: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dict, key, &array), let array,
                  CGPDFArrayGetCount(array) == count else { return nil }
            var values = [CGFloat]()
            for i in 0..<count {
                var value: CGPDFReal = 0
                guard CGPDFArrayGetNumber(array, i, &value), value.isFinite else { return nil }
                values.append(CGFloat(value))
            }
            return values
        }
        guard String(cString: type) == "Form", let box = numbers("BBox", 4) else { safe = false; return }
        let prior = placement, saved = stack
        stack = []
        defer { placement = prior; stack = saved }
        if CGPDFDictionaryGetObject(dict, "Matrix", &entry) {
            guard let m = numbers("Matrix", 6) else { safe = false; return }
            transform(m)
        }
        let area = CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1])
        placement.clip = placement.clip.intersection(area.standardized.applying(placement.transform))
        var resources: CGPDFDictionaryRef?
        let hasResources = CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
        let nested = CGPDFContentStreamCreateWithStream(stream, hasResources ? (resources ?? dict) : dict, content)
        defer { CGPDFContentStreamRelease(nested) }
        inspect(nested)
    }
}
#endif
