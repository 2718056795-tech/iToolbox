import Foundation

struct ImageTextBatch {
    static let limit = 50
    private(set) var text = ""
    private(set) var completed = 0
    private(set) var issues = [String]()

    mutating func record(_ raw: String, number: Int, grouped: Bool) {
        let body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            fail(number, "没有识别到文字")
            return
        }
        let heading = grouped ? "## 第 \(number) 张\n\n" : ""
        // Line-initial signs in receipts and statements are data, not list
        // markers. Also keep a literal ruler through Markdown → TXT.
        let escaped = DocumentMarkdown.escape(body).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { line -> String in
                if line == "---" || line.hasPrefix("+ ") || line.hasPrefix("- ") { return "\\" + line }
                return String(line)
            }.joined(separator: "\n")
        let entry = (text.isEmpty ? "" : "\n\n") + heading + escaped
        guard entry.utf8.count <= DocumentMarkdown.outputLimit - text.utf8.count else {
            fail(number, "合并后超过 2 MB，请单独识别")
            return
        }
        text += entry
        completed += 1
    }

    mutating func fail(_ number: Int, _ reason: String) {
        issues.append("第 \(number) 张 · \(reason)")
    }
}

#if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import ImageIO
import UniformTypeIdentifiers

/// ImageIO can thumbnail PDFs too. Validate the detected type on the same
/// source used to decode, regardless of the filename or the number of frames.
enum ImageFileSource {
    static func open(_ file: URL) -> CGImageSource? {
        guard file.isFileURL, let source = CGImageSourceCreateWithURL(
                file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
              type.conforms(to: .image), !type.conforms(to: .pdf) else { return nil }
        return source
    }

    /// Keep page references, never the expanded bitmap or an open handle per
    /// file. A TIFF is a sequence of document pages. An animation isn't.
    struct Page: Sendable {
        let file: URL
        let index: Int
        let count: Int

        func open() throws -> CGImageSource {
            try Task.checkCancellation()
            guard index >= 0, index < count, let source = ImageFileSource.open(file),
                  CGImageSourceGetStatus(source) == .statusComplete,
                  CGImageSourceGetCount(source) == count,
                  count == 1 || ImageFileSource.isTIFF(source) else {
                throw ImportFailure.message("无法读取第 \(index + 1) 页。请检查图片是否完整。")
            }
            return source
        }
    }

    static func isTIFF(_ source: CGImageSource) -> Bool {
        guard let identifier = CGImageSourceGetType(source) else { return false }
        return UTType(identifier as String) == .tiff
    }

    static func documentPages(_ files: [URL], limit: Int) throws -> [Page] {
        guard limit > 0, !files.isEmpty else { throw ImportFailure.message("请选择图片文件。") }
        var pages = [Page]()
        for file in files {
            try Task.checkCancellation()
            let count = try autoreleasepool { () throws -> Int in
                guard let source = open(file), CGImageSourceGetStatus(source) == .statusComplete,
                      CGImageSourceGetCount(source) > 0 else {
                    throw ImportFailure.message("图片损坏，或系统不支持此格式。")
                }
                let count = CGImageSourceGetCount(source)
                guard count == 1 || isTIFF(source) else {
                    throw ImportFailure.message("请选择静态图片或多页 TIFF。动图可先在图片工具中转为静态图。")
                }
                return count
            }
            guard count <= limit - pages.count else {
                throw ImportFailure.message("展开 TIFF 后一次最多处理 \(limit) 页，请分批选择。")
            }
            for index in 0..<count { pages.append(Page(file: file, index: index, count: count)) }
        }
        return pages
    }
}

#if canImport(Vision) && canImport(PDFKit)
extension ImageTextBatch {
    /// Downsample while decoding and apply EXIF orientation before OCR. Work
    /// off the main actor and release each raster before opening the next.
    static func recognize(_ file: URL) async throws -> String {
        try Task.checkCancellation()
        let pages = try ImageFileSource.documentPages([file], limit: Self.limit)
        var result = ""
        for page in pages {
            let text = try autoreleasepool { () throws -> String in
                try recognize(page)
            }
            if pages.count > 1 {
                guard !text.isEmpty else {
                    throw ImportFailure.message("TIFF 第 \(page.index + 1) 页未识别到文字，请检查原件。")
                }
                result += (result.isEmpty ? "" : "\n\n") + "第 \(page.index + 1) 页\n"
            }
            guard text.utf8.count <= DocumentMarkdown.outputLimit - result.utf8.count else {
                throw ImportFailure.message("识别文字超过 2 MB，请分批处理。")
            }
            result += text
        }
        return result
    }

    private static func recognize(_ page: ImageFileSource.Page) throws -> String {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3072
        ]
        let source = try page.open()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, page.index, options as CFDictionary) else {
            throw ImportFailure.message("图片损坏，或系统不支持此格式")
        }
        try Task.checkCancellation()
        return try PDFPageText.recognize(image).map(\.text).joined(separator: "\n")
    }
}
#endif
#endif
