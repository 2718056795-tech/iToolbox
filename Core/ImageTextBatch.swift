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
        guard file.isFileURL, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
              type.conforms(to: .image), !type.conforms(to: .pdf) else { return nil }
        return source
    }
}

#if canImport(Vision) && canImport(PDFKit)
extension ImageTextBatch {
    /// Downsample while decoding and apply EXIF orientation before OCR. Work
    /// off the main actor and release each raster before opening the next.
    static func recognize(_ file: URL) async throws -> String {
        try Task.checkCancellation()
        return try autoreleasepool {
            let options: [CFString: Any] = [
                kCGImageSourceShouldCache: false,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3072
            ]
            guard let source = ImageFileSource.open(file),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw ImportFailure.message("图片损坏，或系统不支持此格式")
            }
            try Task.checkCancellation()
            return try PDFPageText.recognize(image).map(\.text).joined(separator: "\n")
        }
    }
}
#endif
#endif
