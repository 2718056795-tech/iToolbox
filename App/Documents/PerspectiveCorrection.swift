import CoreImage
import UIKit
import Vision

enum PerspectiveCorrection {
    static func detect(_ image: CGImage) throws -> DocumentCorners? {
        try Task.checkCancellation()
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.28
        request.maximumAspectRatio = 1
        request.minimumSize = 0.28
        request.maximumObservations = 12
        request.quadratureTolerance = 32
        request.minimumConfidence = 0.55
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        try Task.checkCancellation()
        return DocumentCorners.select((request.results ?? []).compactMap {
            DocumentCorners(topLeft: $0.topLeft, topRight: $0.topRight,
                            bottomRight: $0.bottomRight, bottomLeft: $0.bottomLeft)
        })
    }

    static func correct(_ image: UIImage, number: Int) throws -> UIImage {
        // Imaging.decode has applied EXIF orientation before detection.
        guard let cg = image.cgImage, let corners = try detect(cg) else {
            throw DocumentIssue("第 \(number) 张未能确定一张完整纸张的四角。请在纸张四周留出少量对比鲜明的背景，或关闭自动校正。",
                                "Couldn't identify one complete sheet in image \(number). Leave a small border of contrasting background around the sheet or turn off automatic correction.")
        }
        let input = CIImage(cgImage: cg)
        let extent = input.extent
        let failed = DocumentIssue("无法校正第 \(number) 张的透视。请关闭自动校正后重试。",
                                   "Couldn't correct the perspective in image \(number). Turn off automatic correction and try again.")
        guard let size = corners.rectifiedSize(in: extent),
              let filter = CIFilter(name: "CIPerspectiveCorrection") else { throw failed }
        filter.setValue(input, forKey: kCIInputImageKey)
        if filter.inputKeys.contains("inputCrop") { filter.setValue(true, forKey: "inputCrop") }
        for (key, point) in [("inputTopLeft", corners.topLeft), ("inputTopRight", corners.topRight),
                             ("inputBottomLeft", corners.bottomLeft), ("inputBottomRight", corners.bottomRight)] {
            filter.setValue(CIVector(cgPoint: corners.point(point, in: extent)), forKey: key)
        }
        try Task.checkCancellation()
        guard let output = filter.outputImage else { throw failed }
        // Core Image may assign an entire input dimension to its corrected
        // extent. Map the complete corrected sheet to the measured grid in
        // the same render pass, accounting for a nonzero origin.
        let bounds = output.extent
        guard !bounds.isInfinite, !bounds.isNull, bounds.minX.isFinite, bounds.minY.isFinite,
              (48...4096).contains(bounds.width), (48...4096).contains(bounds.height) else { throw failed }
        let sx = size.width / bounds.width, sy = size.height / bounds.height
        let transform = CGAffineTransform(a: sx, b: 0, c: 0, d: sy,
                                          tx: -bounds.minX * sx, ty: -bounds.minY * sy)
        let page = output.transformed(by: transform, highQualityDownsample: true)
        guard let raster = PhotoEngine.context.createCGImage(page, from: CGRect(origin: .zero, size: size)) else {
            throw failed
        }
        try Task.checkCancellation()
        return UIImage(cgImage: raster)
    }
}
