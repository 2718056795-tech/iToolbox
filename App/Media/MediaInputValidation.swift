import AVFoundation
import ImageIO
import PDFKit

/// Probe the private copies off the main actor before committing a selection.
/// Keep only one document or small decoded image alive at a time.
enum MediaInputValidation {
    static func check(_ files: [URL], for job: MediaJob) async throws {
        try Task.checkCancellation()
        guard !files.isEmpty, job.multi || files.count == 1 else { throw DocumentIssue.invalid }
        var remaining = PDFBook.limit
        for (index, url) in files.enumerated() {
            try Task.checkCancellation()
            do {
                guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost" else {
                    throw DocumentIssue.invalid
                }
                _ = try url.bytes()
                switch job {
                case .fromPDF:
                    try autoreleasepool { try checkPDF(url) }
                case .movieSize, .videoGIF, .audio, .liveMovie, .liveGIF:
                    try await checkMovie(url, audio: job == .audio)
                case .toPDF, .imageSize, .cutout, .jpg, .png, .rename:
                    try autoreleasepool { try checkImage(url, job: job, remaining: &remaining) }
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                guard files.count > 1 else { throw error }
                throw MediaFailure(tr("第 \(index + 1) 个文件 · ", "File \(index + 1) · ") + error.localizedDescription)
            }
        }
        try Task.checkCancellation()
    }

    private static func checkPDF(_ url: URL) throws {
        let document = try PDFProcessor.openForCopying(url)
        guard document.pageCount <= PDFBook.limit else { throw PDFProcessor.Failure.limit }
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index), let ref = page.pageRef else {
                    throw PDFProcessor.Failure.missingPage(index + 1)
                }
                try PDFWordVisibility.checkOverlays(page, index: index)
                // Check every page's geometry but render only a small first-page
                // sample. Full resolution rendering belongs to PDFImageExport.
                guard PDFRaster.png.layout(mediaBox: ref.getBoxRect(.mediaBox), cropBox: ref.getBoxRect(.cropBox),
                                           sourceRotation: Int(ref.rotationAngle), rotation: 0) != nil,
                      index != 0 || PDFRaster.thumbnail.render(ref) != nil else {
                    throw PDFProcessor.Failure.render(index + 1)
                }
            }
        }
    }

    private static func checkImage(_ url: URL, job: MediaJob, remaining: inout Int) throws {
        guard let source = ImageFileSource.open(url), CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0 else { throw DocumentIssue.invalid }
        let count = CGImageSourceGetCount(source)
        let tiff = ImageFileSource.isTIFF(source)
        if job == .toPDF {
            guard count == 1 || tiff else {
                throw MediaFailure(tr("请选择静态图片或多页 TIFF。", "Select still images or multipage TIFFs."))
            }
            guard count <= remaining else { throw PDFProcessor.Failure.limit }
            remaining -= count
        } else if tiff && count > 1 && job != .rename && job != .cutout {
            throw MediaFailure(tr("多页 TIFF 请使用「多图转 PDF」。", "Use Images to PDF for multipage TIFFs."))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 64
        ]
        let first = job == .cutout ? CGImageSourceGetPrimaryImageIndex(source) : 0
        guard (0..<count).contains(first) else { throw DocumentIssue.invalid }
        if job == .cutout {
            guard let info = CGImageSourceCopyPropertiesAtIndex(source, first, nil) as? [CFString: Any],
                  let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else {
                throw SubjectCutout.Failure.decode
            }
            _ = try SubjectCutout.thumbnailEdge(width: width, height: height)
        }
        for index in first..<(job == .toPDF ? count : first + 1) {
            try Task.checkCancellation()
            try autoreleasepool {
                guard CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) != nil,
                      CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else { throw DocumentIssue.invalid }
            }
        }
    }

    private static func checkMovie(_ url: URL, audio: Bool) async throws {
        guard !["m3u", "m3u8"].contains(url.pathExtension.lowercased()) else { throw DocumentIssue.invalid }
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaFailure(tr("此文件没有视频画面。", "This file has no video track."))
        }
        let range = try await track.load(.timeRange)
        guard range.start.isNumeric, range.duration.isNumeric, range.duration.seconds > 0 else {
            throw DocumentIssue.invalid
        }
        try Task.checkCancellation()
        if audio, try await asset.loadTracks(withMediaType: .audio).isEmpty {
            throw MediaFailure(tr("所选视频没有音轨。", "The selected video has no audio track."))
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 64, height: 64)
        try Task.checkCancellation()
        _ = try await generator.image(at: range.start)
    }
}
