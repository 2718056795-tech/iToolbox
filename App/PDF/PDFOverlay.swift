import PDFKit
import UIKit

/// Core Graphics replays a page's content stream but not its annotations.
/// Never silently drop a signature, link, field or even an unmarked page.
enum PDFOverlay {
    static func write(_ input: URL, to output: URL, strippingAnnotations: Bool = false,
                      paint: (Int, Int, CGSize, CGContext) -> Void) throws {
        guard !DocumentDisk.fm.fileExists(atPath: output.path) else { throw DocumentIssue.write }
        let document = try PDFProcessor.openForEditing(input)
        let count = document.pageCount
        guard count <= PDFBook.limit else { throw PDFProcessor.Failure.limit }
        for i in 0..<count {
            try Task.checkCancellation()
            guard let page = document.page(at: i), let ref = page.pageRef else {
                throw PDFProcessor.Failure.missingPage(i + 1)
            }
            guard PDFTextVisibility.hasStableAppearance(page, keepingForm: strippingAnnotations) else {
                throw PDFProcessor.Failure.covered(i + 1)
            }
            if strippingAnnotations {
                guard try PDFAnnotationRemoval.canRemove(from: page) else {
                    throw DocumentIssue("第 \(i + 1) 页的批注可能遮挡内容，请保留批注，或先在副本中完成脱敏并核对。",
                                        "Annotations on page \(i + 1) may conceal content. Keep them or redact and verify a copy first.")
                }
                continue
            }
            var annotations: CGPDFArrayRef?
            if !page.annotations.isEmpty || (ref.dictionary.map {
                CGPDFDictionaryGetArray($0, "Annots", &annotations)
            } == true && (annotations.map { CGPDFArrayGetCount($0) } ?? 0) > 0) {
                throw DocumentIssue("这份 PDF 含批注、链接或表单。请提供已扁平化的副本，以免丢失内容。",
                                    "Use a flattened copy to avoid losing annotations, links or forms.")
            }
        }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        var failed: Error?
        var verified = false
        defer { if !verified { DocumentDisk.clean(output) } }
        try renderer.writePDF(to: output) { context in
            for i in 0..<count {
                if Task.isCancelled { failed = CancellationError(); return }
                guard let ref = document.page(at: i)?.pageRef,
                      let layout = PDFRaster.png.layout(mediaBox: ref.getBoxRect(.mediaBox),
                          cropBox: ref.getBoxRect(.cropBox), sourceRotation: Int(ref.rotationAngle), rotation: 0)
                else { failed = PDFProcessor.Failure.missingPage(i + 1); return }
                let crop = layout.crop.size
                let size = Int(ref.rotationAngle) % 180 == 0 ? crop : CGSize(width: crop.height, height: crop.width)
                guard min(size.width, size.height) > 0, max(size.width, size.height) < 30_000 else {
                    failed = DocumentIssue.invalid
                    return
                }
                let rect = CGRect(origin: .zero, size: size)
                context.beginPage(withBounds: rect, pageInfo: [:])
                let c = context.cgContext
                c.saveGState()
                c.translateBy(x: 0, y: size.height)
                c.scaleBy(x: 1, y: -1)
                c.concatenate(ref.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
                c.drawPDFPage(ref)
                c.restoreGState()
                paint(i, count, size, c)
            }
        }
        if let failed { throw failed }
        try DocumentDisk.verify(output, pages: count)
        verified = true
    }
}
