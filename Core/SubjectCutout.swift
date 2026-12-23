import Foundation

enum SubjectBackground: String, CaseIterable, Sendable {
    case clear = "透明", white = "白色", blue = "蓝色", red = "红色"
}

#if canImport(Vision)
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

enum SubjectCutout {
    enum Failure: LocalizedError {
        case unavailable, recognition, decode, tooLarge, noSubject, render, write

        var errorDescription: String? {
            switch self {
            case .unavailable: return "此设备当前无法使用系统前景识别，请在支持抠图的设备上重试。"
            case .recognition: return "系统未能完成主体识别。请试试更小的图片，或稍后重试。"
            case .decode: return "无法读取这张图片，请选择完整的静态照片。"
            case .tooLarge: return "原图过大，请先将图片缩小到 1 亿像素以内。"
            case .noSubject: return "没有识别到可分离的主体，请换一张主体和背景更分明的照片。"
            case .render: return "无法合成抠图结果，请缩小原图后重试。"
            case .write: return "无法保存 PNG，请检查可用空间和文件名是否重复。"
            }
        }
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let pixelLimit = 12_000_000
    private static let edgeLimit = 4096

    static func write(_ source: URL, background: SubjectBackground, to destination: URL) throws {
        try Task.checkCancellation()
        guard #available(iOS 17.0, macOS 14.0, *) else { throw Failure.unavailable }
        try autoreleasepool {
            let image = try load(source)
            try Task.checkCancellation()
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            let request = VNGenerateForegroundInstanceMaskRequest()
            let mask: CIImage
            do {
                try handler.perform([request])
                try Task.checkCancellation()
                guard let result = request.results?.first, !result.allInstances.isEmpty else {
                    throw Failure.noSubject
                }
                let buffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
                // The mask stores coverage, not colour. A gamma correction
                // would change the opacity of hair and other soft edges.
                mask = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            } catch let failure as Failure {
                throw failure
            } catch {
                try Task.checkCancellation()
                throw Failure.recognition
            }
            try save(image, mask: mask, background: background, to: destination)
        }
    }

    // Decode the primary still only. Image I/O applies all EXIF orientations,
    // including mirrors, once so Vision and the compositor see the same pixels.
    static func load(_ url: URL) throws -> CGImage {
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true
        else { throw Failure.decode }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard index < CGImageSourceGetCount(source),
              let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { throw Failure.decode }
        let edge = try thumbnailEdge(width: width, height: height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: edge
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary),
              image.width <= edgeLimit, image.height <= edgeLimit,
              image.width * image.height <= pixelLimit else { throw Failure.decode }
        return image
    }

    static func thumbnailEdge(width: Int, height: Int) throws -> Int {
        guard width > 0, height > 0 else { throw Failure.decode }
        guard width <= 100_000_000 / height else { throw Failure.tooLarge }
        let longest = max(width, height)
        let scale = min(1, sqrt(Double(pixelLimit) / Double(width * height)))
        var edge = min(edgeLimit, Int(Double(longest) * scale))
        // Allow for Image I/O rounding the shorter edge up to a whole pixel.
        if edge * ((min(width, height) * edge + longest - 1) / longest) > pixelLimit { edge -= 1 }
        return edge
    }

    // This stage can be tested with a synthetic coverage mask without
    // substituting anything for Vision in the actual file import path.
    static func save(_ image: CGImage, mask: CIImage, background: SubjectBackground, to url: URL) throws {
        try Task.checkCancellation()
        let files = FileManager.default
        guard url.isFileURL, url.pathExtension.lowercased() == "png",
              !files.fileExists(atPath: url.path) else { throw Failure.write }
        let original = CIImage(cgImage: image)
        let rect = original.extent
        guard mask.extent == rect, let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.render }
        // Reduce to one pixel per extreme rather than allocating a full-size
        // CPU mask. A constant field cannot separate a subject from paper.
        func coverage(_ filter: String) -> UInt8 {
            let reduced = mask.applyingFilter(filter, parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
            var pixel = [UInt8](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                context.render(reduced, toBitmap: base, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                               format: .RGBA8, colorSpace: nil)
            }
            return pixel[0]
        }
        guard coverage("CIAreaMinimum") < coverage("CIAreaMaximum") else { throw Failure.noSubject }
        try Task.checkCancellation()
        let clear = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: rect)
        let foreground = original.applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: clear
        ])
        let fill: CIColor?
        switch background {
        case .clear: fill = nil
        case .white: fill = CIColor(red: 1, green: 1, blue: 1)
        case .blue: fill = CIColor(red: 0, green: 0, blue: 1)
        case .red: fill = CIColor(red: 1, green: 0, blue: 0)
        }
        // Composite after applying the mask to preserve existing translucency.
        let result = fill.map { foreground.composited(over: CIImage(color: $0).cropped(to: rect)) } ?? foreground
        guard let output = context.createCGImage(result, from: rect, format: .RGBA8, colorSpace: space)
        else { throw Failure.render }
        try Task.checkCancellation()
        let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".png")
        defer { try? files.removeItem(at: temporary) }
        guard let sink = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw Failure.write }
        CGImageDestinationAddImage(sink, output, nil)
        guard CGImageDestinationFinalize(sink),
              let check = CGImageSourceCreateWithURL(temporary as CFURL, nil),
              CGImageSourceGetStatus(check) == .statusComplete, CGImageSourceGetCount(check) == 1
        else { throw Failure.write }
        try Task.checkCancellation()
        do { try files.moveItem(at: temporary, to: url) }
        catch { throw Failure.write }
    }
}
#endif
