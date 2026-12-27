import Foundation
import ImageIO
import PDFKit
import Vision

/// This serial worker never retains page rasters between requests.
actor TableReader {
    enum Source {
        case image(URL)
        case page(PDFLeaf, number: Int)

        var number: Int {
            if case .page(_, let number) = self { return number }
            return 1
        }
    }

    static let limit = 30

    func inputs(for file: URL, format: ImportFormat) throws -> [Source] {
        try Task.checkCancellation()
        if format == .images { return [.image(file)] }
        let count = try open(file).pageCount
        try checkCount(count)
        return (0..<count).map { .page(PDFLeaf(file: file, name: file.lastPathComponent, index: $0), number: $0 + 1) }
    }

    func checkCount(_ count: Int) throws {
        guard count > 0, count <= Self.limit else {
            throw MediaFailure("一次可识别 1 至 \(Self.limit) 页。请在「PDF 工具」中选择需要的页面。")
        }
    }

    private func open(_ url: URL) throws -> PDFDocument {
        guard url.isFileURL, let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw PDFProcessor.Failure.invalid
        }
        guard !document.isLocked else { throw PDFProcessor.Failure.locked }
        guard document.allowsCopying else { throw PDFProcessor.Failure.copyRestricted }
        return document
    }

    private func raster(_ source: Source) throws -> CGImage {
        switch source {
        case .image(let file):
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560
            ]
            // ImageIO can also decode a PDF supplied under an image filename.
            guard let decoder = ImageFileSource.open(file),
                  let image = CGImageSourceCreateThumbnailAtIndex(decoder, 0, options as CFDictionary) else {
                throw MediaFailure("无法读取图片，请换用 JPG、PNG 或 HEIC 原图。")
            }
            return image
        case .page(let leaf, let number):
            let document = try open(leaf.file)
            guard let page = document.page(at: leaf.index) else { throw PDFProcessor.Failure.missingPage(number) }
            // The base raster omits annotations, including opaque masks over cells.
            guard try PDFTextVisibility.isUncovered(page) else { throw PDFProcessor.Failure.covered(number) }
            guard let ref = page.pageRef, let image = PDFRaster.recognition.render(ref, rotation: leaf.rotation) else {
                throw PDFProcessor.Failure.render(number)
            }
            return image
        }
    }

    func preview(_ source: Source) throws -> CGImage {
        try Task.checkCancellation()
        return try raster(source)
    }

    func read(_ source: Source) async throws -> [ExtractedTable] {
        let page = source.number
        try Task.checkCancellation()
        let image = try autoreleasepool { try raster(source) }
        try Task.checkCancellation()
        if #available(iOS 26.0, *), let tables = try? await structured(image, page: page), !tables.isEmpty {
            return tables
        }
        try Task.checkCancellation()
        let pieces = try PDFPageText.recognize(image).map {
            ExtractedTable.Fragment(bounds: $0.bounds, text: $0.text, confidence: $0.confidence)
        }
        try Task.checkCancellation()
        guard let table = ExtractedTable.estimate(pieces, page: page) else { return [] }
        return [table]
    }

    @available(iOS 26.0, *)
    private func structured(_ image: CGImage, page: Int) async throws -> [ExtractedTable] {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        let observations = try await request.perform(on: image, orientation: .up)
        var grids: [ExtractedTable] = []
        for table in observations.flatMap({ $0.document.tables }) {
            try Task.checkCancellation()
            let cells = table.rows.flatMap { row in
                row.map { cell in
                    ExtractedTable.Cell(rows: cell.rowRange, columns: cell.columnRange,
                        text: cell.content.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                        confidence: cell.content.text.lines.compactMap { $0.topCandidates(1).first?.confidence }.min())
                }
            }
            if let grid = ExtractedTable.structured(cells, page: page, number: grids.count + 1) {
                grids.append(grid)
            }
        }
        return grids
    }

    func write(_ tables: [ExtractedTable], into directory: URL) throws -> [URL] {
        guard !tables.isEmpty else { throw MediaFailure("没有可以导出的表格。") }
        var outputs = [URL]()
        var complete = false
        defer {
            if !complete { for output in outputs { DocumentDisk.clean(output) } }
        }
        for table in tables {
            try Task.checkCancellation()
            guard (1...500).contains(table.rows.count), (1...64).contains(table.width),
                  table.rows.allSatisfy({ $0.count == table.width }) else { throw DocumentIssue.invalid }
            let url = try DocumentDisk.available(directory, "第\(table.page)页-表\(table.number)", "csv")
            let temporary = directory.appending(path: UUID().uuidString)
            let bytes = table.csv()
            try bytes.write(to: temporary, options: .withoutOverwriting)
            defer { DocumentDisk.clean(temporary) }
            guard try temporary.bytes() == bytes.count else { throw DocumentIssue.write }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temporary, to: url)
            outputs.append(url)
        }
        try Task.checkCancellation()
        complete = true
        return outputs
    }
}
