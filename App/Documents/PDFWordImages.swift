import UIKit

/// Only persist pixels actually painted inside CropBox. Quartz resolves nested
/// Form resources, CTM, soft masks, clipping paths, overpainting and rotation
/// before we split artwork. Never put an entire raw XObject into the DOCX:
/// even an apparently correct DrawingML crop would expose its hidden pixels.
enum PDFWordImages {
    /// Fallback pages are the final paper appearance. Never let changing
    /// a Word page background reveal white marks drawn on transparent paper.
    static func png(_ image: CGImage) throws -> Data {
        try Task.checkCancellation()
        if image.alphaInfo == .none || image.alphaInfo == .noneSkipLast || image.alphaInfo == .noneSkipFirst {
            return try encode(image)
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw PDFProcessor.Failure.write }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(bounds)
        ctx.draw(image, in: bounds)
        guard let flat = ctx.makeImage() else { throw PDFProcessor.Failure.write }
        return try encode(flat)
    }

    private static func encode(_ image: CGImage) throws -> Data {
        try Task.checkCancellation()
        guard let data = autoreleasepool(invoking: { UIImage(cgImage: image).pngData() }) else {
            throw PDFProcessor.Failure.write
        }
        try Task.checkCancellation()
        return data
    }

    /// The analysis bitmap is on white paper. Recover the original alpha for
    /// unchanged ink and make erased white regions transparent over Word shapes.
    static func crop(_ source: CGImage, rect: CGRect, edited: UnsafeMutableBufferPointer<SIMD4<UInt8>>) throws -> Data {
        guard let part = source.cropping(to: rect) else { throw PDFProcessor.Failure.write }
        let width = part.width, height = part.height
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let raw = ctx.data else { throw PDFProcessor.Failure.write }
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = raw.bindMemory(to: SIMD4<UInt8>.self, capacity: width * height)
        let left = Int(rect.minX), top = Int(rect.minY)
        for y in 0..<height {
            if y.isMultiple(of: 128) { try Task.checkCancellation() }
            for x in 0..<width {
                let i = y * width + x
                let original = pixels[i]
                let final = edited[(top + y) * source.width + left + x]
                // White-on-white areas can encode shapes in alpha alone.
                // Discard that channel for paper and near-transparent marks
                // while keeping real, visible soft edges of embedded logos.
                if min(final.x, final.y, final.z) >= 253 {
                    pixels[i] = .zero
                    continue
                }
                if original.w < 8 {
                    pixels[i] = final
                    continue
                }
                let white = 255 - Int(original.w)
                if abs(Int(original.x) + white - Int(final.x)) > 1 ||
                   abs(Int(original.y) + white - Int(final.y)) > 1 ||
                   abs(Int(original.z) + white - Int(final.z)) > 1 {
                    pixels[i] = final
                }
            }
        }
        guard let output = ctx.makeImage() else { throw PDFProcessor.Failure.write }
        return try encode(output)
    }
}
