import UIKit

/// Only persist pixels actually painted inside CropBox. Quartz resolves nested
/// Form resources, CTM, soft masks, clipping paths, overpainting and rotation
/// before we split artwork. Never put an entire raw XObject into the DOCX:
/// even an apparently correct DrawingML crop would expose its hidden pixels.
enum PDFWordImages {
    static func png(_ image: CGImage) throws -> Data {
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
                let white = 255 - Int(original.w)
                if abs(Int(original.x) + white - Int(final.x)) > 1 ||
                   abs(Int(original.y) + white - Int(final.y)) > 1 ||
                   abs(Int(original.z) + white - Int(final.z)) > 1 {
                    pixels[i] = final == SIMD4<UInt8>(repeating: 255) ? .zero : final
                }
            }
        }
        guard let output = ctx.makeImage() else { throw PDFProcessor.Failure.write }
        return try png(output)
    }
}
