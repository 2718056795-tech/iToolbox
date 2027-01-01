import Foundation
import ImageIO
import PDFKit
import Vision

/// This serial worker never retains page rasters between requests.
actor TableReader {
    enum Source: Sendable {
        case imagePage(ImageFileSource.Page)
        case page(PDFLeaf, number: Int)

        // Single-image callers must not accidentally open just the first TIFF page.
        static func image(_ url: URL) -> Self {
            .imagePage(.init(file: url, index: 0, count: 1))
        }

        var number: Int {
            switch self {
            case .imagePage(let page): return page.index + 1
            case .page(_, let number): return number
            }
        }
    }

    static let limit = 30

    func inputs(for file: URL, format: ImportFormat) throws -> [Source] {
        try Task.checkCancellation()
        if format == .images {
            return try ImageFileSource.documentPages([file], limit: Self.limit).map(Source.imagePage)
        }
        let count = try open(file).pageCount
        try checkCount(count)
        return (0..<count).map { .page(PDFLeaf(file: file, name: file.lastPathComponent, index: $0), number: $0 + 1) }
    }

    func checkCount(_ count: Int) throws {
        guard count > 0, count <= Self.limit else {
            throw DocumentIssue("一次可识别 1 至 \(Self.limit) 页，含 TIFF 的各页。请分批选择或在「PDF 工具」中选页。",
                                "Choose 1–\(Self.limit) pages, including all TIFF pages. Split the batch or select PDF pages.")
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
        case .imagePage(let page):
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560
            ]
            let decoder: CGImageSource
            do { decoder = try page.open() }
            catch is CancellationError { throw CancellationError() }
            catch { throw MediaFailure(error.localizedDescription) }
            guard let image = CGImageSourceCreateThumbnailAtIndex(decoder, page.index, options as CFDictionary) else {
                throw DocumentIssue("无法读取图片的第 \(page.index + 1) 页，请检查原图。",
                                    "Cannot decode image page \(page.index + 1). Check the original.")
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

    func read(_ source: Source, page: Int? = nil) async throws -> [ExtractedTable] {
        let result = try await recognize(source, page: page ?? source.number)
        return try result.completeTables()
    }

    func recognize(_ source: Source, page: Int) async throws -> ExtractedTable.PageResult {
        try Task.checkCancellation()
        let image = try autoreleasepool { try raster(source) }
        try Task.checkCancellation()
        if #available(iOS 26.0, *), let result = try? await structured(image, page: page),
           !result.tables.isEmpty || !result.omissions.isEmpty {
            return result
        }
        try Task.checkCancellation()
        let pieces = try PDFPageText.recognize(image).map {
            ExtractedTable.Fragment(bounds: $0.bounds, text: $0.text, confidence: $0.confidence)
        }
        try Task.checkCancellation()
        guard let table = ExtractedTable.estimate(pieces, page: page) else { return .init() }
        return .init(tables: [table])
    }

    @available(iOS 26.0, *)
    private func structured(_ image: CGImage, page: Int) async throws -> ExtractedTable.PageResult {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        let observations = try await request.perform(on: image, orientation: .up)
        var result = ExtractedTable.PageResult()
        for table in observations.flatMap({ $0.document.tables }) {
            try Task.checkCancellation()
            let cells = table.rows.flatMap { row in
                row.map { cell in
                    ExtractedTable.Cell(rows: cell.rowRange, columns: cell.columnRange,
                        text: cell.content.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                        confidence: cell.content.text.lines.compactMap { $0.topCandidates(1).first?.confidence }.min())
                }
            }
            result.append(cells, page: page)
        }
        return result
    }

    func spreadsheetFiles(_ files: [URL], names: [String]) throws -> SpreadsheetFiles.Selection {
        try SpreadsheetFiles.read(files, displayNames: names)
    }

    func write(_ tables: [ExtractedTable], into directory: URL, preserveSpelling: Bool = false) throws -> [URL] {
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
            let count = try table.stageCSV(at: temporary, preserveSpelling: preserveSpelling)
            defer { DocumentDisk.clean(temporary) }
            guard try temporary.bytes() == count else { throw DocumentIssue.write }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temporary, to: url)
            outputs.append(url)
        }
        try Task.checkCancellation()
        complete = true
        return outputs
    }
}
