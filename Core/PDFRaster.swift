import Foundation
#if canImport(PDFKit)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#endif

/// Keep the standalone converter, PDF workspace and text recognition on the
/// same visible page bounds. The caller checks the source's permissions first.
enum PDFRaster {
    case png, recognition, thumbnail, preview, compression

    func layout(mediaBox: CGRect, cropBox: CGRect, sourceRotation: Int,
                rotation: Int, maximumEdge: Int? = nil) -> (crop: CGRect, target: CGRect)? {
        for box in [mediaBox, cropBox] {
            guard !box.isEmpty, !box.isNull, !box.isInfinite,
                  box.origin.x.isFinite, box.origin.y.isFinite,
                  box.width.isFinite, box.height.isFinite else { return nil }
        }
        let crop = cropBox.intersection(mediaBox)
        guard !crop.isNull, !crop.isEmpty else { return nil }
        var edge: CGFloat
        let limit: CGFloat
        switch self {
        case .png:       (edge, limit) = (2400, 3)
        // The scan reader supplies a native pixel cap. A small physical
        // MediaBox can still hold a detailed, high-resolution receipt.
        case .compression: (edge, limit) = (2000, .greatestFiniteMagnitude)
        case .recognition: (edge, limit) = (2048, 4)
        case .thumbnail: (edge, limit) = (384, .greatestFiniteMagnitude)
        case .preview:   (edge, limit) = (2880, .greatestFiniteMagnitude)
        }
        if let maximumEdge {
            guard maximumEdge > 0 else { return nil }
            edge = min(edge, CGFloat(maximumEdge))
        }
        let longest = max(crop.width, crop.height)
        let scale = min(limit, edge / longest)
        let swapped = (sourceRotation % 360 + rotation % 360) % 180 != 0
        // Clamp after rounding as e.g. 1101 * (2400 / 1101) can exceed 2400.
        func pixels(_ side: CGFloat) -> CGFloat {
            // Avoid adding a white row to a 2:1 scan (e.g. 60 * (2000 / 120)).
            let length = self == .compression ? (side / longest) * edge : side * scale
            return min(edge, ceil(length))
        }
        let width = pixels(swapped ? crop.height : crop.width)
        let height = pixels(swapped ? crop.width : crop.height)
        guard width >= 1, height >= 1 else { return nil }
        return (crop, CGRect(x: 0, y: 0, width: width, height: height))
    }

    #if canImport(PDFKit)
    func render(_ page: CGPDFPage, rotation: Int = 0, transparent: Bool = false,
                maximumEdge: Int? = nil) -> CGImage? {
        guard let (crop, target) = layout(mediaBox: page.getBoxRect(.mediaBox),
                                          cropBox: page.getBoxRect(.cropBox),
                                          sourceRotation: Int(page.rotationAngle), rotation: rotation,
                                          maximumEdge: maximumEdge),
              let context = CGContext(data: nil, width: Int(target.width), height: Int(target.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: (transparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { return nil }
        // Keep the white paper separate from the PDF graphics state. A page
        // may rely on the default black fill for its first text or path.
        context.saveGState()
        if transparent {
            context.clear(target)
        } else {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(target)
        }
        context.restoreGState()
        // Source and edit are both clockwise in PDF space. Rotate once
        // around the intersection of the original CropBox and MediaBox.
        // Rounding up the raster must not stretch one axis independently.
        let degrees = (Int(page.rotationAngle) % 360 + rotation % 360) % 360
        let swapped = degrees % 180 != 0
        let scale = min(target.width / (swapped ? crop.height : crop.width),
                        target.height / (swapped ? crop.width : crop.height))
        guard scale.isFinite, scale > 0, crop.midX.isFinite, crop.midY.isFinite else { return nil }
        context.translateBy(x: target.midX, y: target.midY)
        context.rotate(by: -CGFloat(degrees) * .pi / 180)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -crop.midX, y: -crop.midY)
        context.clip(to: crop)
        if maximumEdge != nil { context.interpolationQuality = .high }
        context.drawPDFPage(page)
        return context.makeImage()
    }

    static func writePNG(_ image: CGImage, to file: URL) -> Bool {
        guard file.isFileURL else { return false }
        let temporary = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".png")
        let files = FileManager.default
        defer { try? files.removeItem(at: temporary) }
        guard let destination = CGImageDestinationCreateWithURL(
            temporary as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return false }
        do {
            try files.moveItem(at: temporary, to: file)
            return true
        } catch {
            return false
        }
    }
    #endif
}
