import UIKit
import ImageIO

enum MediaProcessor {
    static func run(_ job: MediaJob, _ inputs: [MediaFile], _ limit: Int64?,
                    _ name: String, _ folder: URL, background: SubjectBackground = .clear,
                    clip: VideoGIF? = nil, progress: Progress? = nil, pdfFormat: DocumentTool = .png,
                    splitLong: Bool = false) async throws -> [URL] {
        guard let input = inputs.first else { throw MediaFailure("请选择原件。") }
        try Task.checkCancellation()
        let source = input.url
        if job.compresses {
            guard let limit, limit > 0 else { throw MediaFailure("请输入有效的目标大小。") }
            if input.bytes <= limit {
                // A file extension and a small file size do not establish that this is valid media.
                if job == .movieSize {
                    try await MediaVideo.validateMovie(source)
                } else {
                    _ = try decode(source, edge: 64)
                }
                let copy = folder.appendingPathComponent("原件副本").appendingPathExtension(source.pathExtension)
                try FileManager.default.copyItem(at: source, to: copy)
                return [copy]
            }
            if job == .movieSize {
                let url = folder.appendingPathComponent("压缩视频.mp4")
                try await MediaVideo.compress(source, to: url, limit: limit)
                return [url]
            }
            let url = folder.appendingPathComponent("压缩图片.jpg")
            let result = try compress(source, maxBytes: limit)
            try result.write(to: url, options: .atomic)
            return [url]
        }
        switch job {
        case .cutout:
            return try inputs.enumerated().map { index, file in
                try Task.checkCancellation()
                let number = String(format: "%03d", file.selectionNumber ?? (index + 1))
                let url = folder.appendingPathComponent("主体_\(number)_\(background.rawValue).png")
                try SubjectCutout.write(file.url, background: background, to: url)
                return url
            }
        case .jpg, .png:
            let url = folder.appendingPathComponent(job == .jpg ? "图片.jpg" : "图片.png")
            let image = try decode(source, edge: 6144)
            let data = job == .png ? image.pngData() : opaque(image).jpegData(compressionQuality: 0.95)
            guard let data else { throw MediaFailure("无法将此图片编码为指定格式。") }
            try data.write(to: url, options: .atomic)
            return [url]
        case .toPDF:
            let url = try DocumentDisk.available(folder, "图片合集", "pdf")
            try createPDF(inputs, at: url, progress: progress ?? Progress(totalUnitCount: 1))
            return [url]
        case .fromPDF:
            return try PDFImageExport.run(inputs.map(\.url), format: pdfFormat, in: folder,
                                          progress: progress ?? Progress(totalUnitCount: 1), splitLong: splitLong)
        case .rename:
            guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else {
                throw MediaFailure("请输入有效的文件名前缀。")
            }
            return try inputs.enumerated().map { index, input in
                try Task.checkCancellation()
                let number = String(format: "_%03d", index + 1)
                let output = folder.appendingPathComponent(name + number)
                    .appendingPathExtension(input.url.pathExtension)
                try FileManager.default.copyItem(at: input.url, to: output)
                return output
            }
        case .liveMovie:
            let url = folder.appendingPathComponent("实况视频.mov")
            try FileManager.default.copyItem(at: source, to: url)
            return [url]
        case .videoGIF:
            guard let clip else { throw MediaFailure("请选择要生成动图的片段。") }
            let url = folder.appendingPathComponent("视频片段.gif")
            try await MediaVideo.gif(source, to: url, start: clip.start, duration: clip.duration,
                                     fps: clip.fps, progress: progress)
            return [url]
        case .liveGIF:
            let url = folder.appendingPathComponent("实况动画.gif")
            try await MediaVideo.gif(source, to: url)
            return [url]
        case .audio:
            let url = folder.appendingPathComponent("音频.m4a")
            try await MediaVideo.audio(source, to: url)
            return [url]
        case .imageSize, .movieSize:
            throw MediaFailure("请重新选择压缩格式。")
        }
    }

    private static func decode(_ url: URL, edge: Int) throws -> UIImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: edge
        ]
        guard let source = ImageFileSource.open(url) else { throw MediaFailure("图片损坏，或系统无法解码此格式。") }
        if ImageFileSource.isTIFF(source), CGImageSourceGetCount(source) > 1 {
            throw MediaFailure("请选择单页图片。多页 TIFF 可通过「多图转 PDF」保留全部页面。")
        }
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw MediaFailure("图片损坏，或系统无法解码此格式。")
        }
        return UIImage(cgImage: cg)
    }

    private static func whiteCanvas(_ size: CGSize, draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.white.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            draw(renderer.cgContext)
        }
    }

    private static func opaque(_ image: UIImage) -> UIImage {
        whiteCanvas(image.size) { _ in image.draw(at: .zero) }
    }

    /// Check actual encoded bytes for each quality, then reduce dimensions when needed.
    private static func compress(_ source: URL, maxBytes: Int64) throws -> Data {
        var edge = 4096
        while edge >= 64 {
            try Task.checkCancellation()
            let result: Data? = try autoreleasepool {
                let image = opaque(try decode(source, edge: edge))
                edge = Int(max(image.size.width, image.size.height) * 0.75)
                var low = 15, high = 95
                var best: Data?
                while low <= high {
                    try Task.checkCancellation()
                    let mid = (low + high) / 2
                    guard let data = image.jpegData(compressionQuality: CGFloat(mid) / 100) else {
                        throw MediaFailure("系统无法编码此图片。")
                    }
                    if data.count <= maxBytes {
                        best = data
                        low = mid + 1
                    } else {
                        high = mid - 1
                    }
                }
                return best
            }
            if let result { return result }
        }
        throw MediaFailure("已尝试降低画质和尺寸，仍无法满足上限。请增大目标大小。")
    }

    private static func createPDF(_ inputs: [MediaFile], at url: URL, progress: Progress) throws {
        try PDFProcessor.check(progress)
        let pages = try ImageFileSource.documentPages(inputs.map(\.url), limit: PDFBook.limit)
        progress.totalUnitCount = Int64(pages.count)
        progress.completedUnitCount = 0
        var verified = false
        defer { if !verified { DocumentDisk.clean(url) } }
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        var failure: Error?
        try renderer.writePDF(to: url) { context in
            for page in pages {
                do {
                    try PDFProcessor.check(progress)
                    try autoreleasepool {
                        let image = try Imaging.decode(page, edge: 3072)
                        let size = image.size
                        let scale = min(bounds.width / size.width, bounds.height / size.height)
                        let width = size.width * scale, height = size.height * scale
                        context.beginPage()
                        image.draw(in: CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                              width: width, height: height))
                        progress.completedUnitCount += 1
                    }
                } catch {
                    failure = error
                    break
                }
            }
        }
        if let failure { throw failure }
        try PDFProcessor.check(progress)
        try DocumentDisk.verify(url, pages: pages.count)
        verified = true
    }
}
