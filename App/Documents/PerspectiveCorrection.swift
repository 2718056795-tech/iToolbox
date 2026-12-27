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
            throw DocumentIssue("第 \(number) 张未能确定一张完整纸张的四角。请让纸张占满画面并与背景区分，或关闭自动校正。",
                                "Couldn't identify one complete sheet in image \(number). Use a contrasting background or turn off automatic correction.")
        }
        let input = CIImage(cgImage: cg)
        let extent = input.extent
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { throw DocumentIssue.invalid }
        filter.setValue(input, forKey: kCIInputImageKey)
        for (key, point) in [("inputTopLeft", corners.topLeft), ("inputTopRight", corners.topRight),
                             ("inputBottomLeft", corners.bottomLeft), ("inputBottomRight", corners.bottomRight)] {
            filter.setValue(CIVector(cgPoint: corners.point(point, in: extent)), forKey: key)
        }
        try Task.checkCancellation()
        guard let output = filter.outputImage, !output.extent.isInfinite, !output.extent.isNull,
              output.extent.width.isFinite, output.extent.height.isFinite,
              min(output.extent.width, output.extent.height) >= 48,
              max(output.extent.width, output.extent.height) <= 4096,
              let raster = PhotoEngine.context.createCGImage(output, from: output.extent) else {
            throw DocumentIssue("无法校正第 \(number) 张的透视。请关闭自动校正后重试。",
                                "Couldn't correct the perspective in image \(number). Turn off automatic correction and try again.")
        }
        try Task.checkCancellation()
        return UIImage(cgImage: raster)
    }
}
