import Foundation

enum PDFOutput: String, CaseIterable, Sendable {
    case combined = "合并为 PDF"
    case split = "逐页拆分"
    case images = "PDF 转图片"
    case compressed = "压缩 PDF"
    case text = "提取文字"
    case searchable = "可搜索 PDF"
}

#if canImport(PDFKit)
import PDFKit

/// Called by the serial document worker. Only local file URLs and page descriptions leave it.
enum PDFProcessor {
    enum Failure: LocalizedError {
        case invalid, locked, copyRestricted, encrypted, assemblyRestricted, changesRestricted
        case empty, limit, covered(Int), missingPage(Int), render(Int), noText, recognition, textLayer(Int), write

        var errorDescription: String? {
            switch self {
            case .invalid: return "无法读取 PDF，请检查文件是否完整且可访问。"
            case .locked: return "此 PDF 已锁定，需要密码才能打开。当前不支持输入 PDF 密码。"
            case .copyRestricted: return "此 PDF 不允许复制内容，无法提取文字或复制页面。"
            case .encrypted: return "此 PDF 已加密，可以阅读，但不能在这里编辑。若只需文字，可使用「笔记与转写」。"
            case .assemblyRestricted: return "此 PDF 不允许插入、删除或旋转页面，无法整理。"
            case .changesRestricted: return "此 PDF 不允许修改文档内容，无法编辑。"
            case .empty: return "请至少选择一页 PDF。"
            case .limit: return "一次最多整理 \(PDFBook.limit) 页。"
            case .covered(let page): return "第 \(page) 页含批注、表单、图层或动态内容。为避免露出被遮挡的内容，请使用已扁平化并核对过的副本。"
            case .missingPage(let page): return "无法读取第 \(page) 页，请检查原文件。"
            case .render(let page): return "无法将第 \(page) 页转为图片，请检查页面尺寸或可用内存。"
            case .noText: return "所选页面没有可提取的文字层，本机文字识别也没有找到清晰的文字。"
            case .recognition: return "页面没有可提取的文字层，未能完成本机文字识别，请选择少量页面重试。"
            case .textLayer(let page): return "第 \(page) 页的文字层未能通过搜索验证，未导出文件。请检查页面或选择其他页面重试。"
            case .write: return "未能写出完整文件，请检查可用空间或更换 PDF。"
            }
        }
    }

    static func openForCopying(_ file: URL) throws -> PDFDocument {
        try Task.checkCancellation()
        guard file.isFileURL, let document = PDFDocument(url: file) else { throw Failure.invalid }
        guard !document.isLocked else { throw Failure.locked }
        guard document.allowsCopying else { throw Failure.copyRestricted }
        guard document.pageCount > 0 else { throw Failure.invalid }
        return document
    }

    static func openForEditing(_ file: URL) throws -> PDFDocument {
        let document = try openForCopying(file)
        guard !document.isEncrypted else { throw Failure.encrypted }
        guard document.allowsDocumentAssembly else { throw Failure.assemblyRestricted }
        guard document.allowsDocumentChanges else { throw Failure.changesRestricted }
        return document
    }

    // PDFKit can open some protected documents for reading. Check copy permission on the
    // same document used for extraction, without granting access to the editor or writer.
    static func forEachTextPage(_ file: URL, progress: Progress? = nil,
                                _ visit: (Int, PDFPage) throws -> Void) throws {
        let document = try openForCopying(file)
        guard document.pageCount <= PDFBook.limit else { throw Failure.limit }
        progress?.totalUnitCount = Int64(document.pageCount)
        progress?.completedUnitCount = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            if progress?.isCancelled == true { throw CancellationError() }
            guard let page = document.page(at: index) else { throw Failure.missingPage(index + 1) }
            try visit(index, page)
            progress?.completedUnitCount = Int64(index + 1)
        }
    }

    static func inspect(_ file: URL, name: String) throws -> [PDFLeaf] {
        let document = try openForEditing(file)
        guard document.pageCount <= PDFBook.limit else { throw Failure.limit }
        return try (0..<document.pageCount).map { index in
            try Task.checkCancellation()
            guard document.page(at: index) != nil else { throw Failure.missingPage(index + 1) }
            return PDFLeaf(file: file, name: name, index: index)
        }
    }

    static func export(_ pages: [PDFLeaf], as mode: PDFOutput, to folder: URL, progress: Progress,
                       compressionTarget: Int = 0) throws -> [URL] {
        guard !pages.isEmpty else { throw Failure.empty }
        guard pages.count <= PDFBook.limit else { throw Failure.limit }
        guard folder.isFileURL else { throw Failure.write }
        try check(progress)
        // Never expose a partly written document or overwrite a source with the same name.
        let files = FileManager.default
        let staging = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var published: [URL] = []
        var complete = false
        defer {
            try? files.removeItem(at: staging)
            if !complete { for file in published { try? files.removeItem(at: file) } }
        }
        do {
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            let outputs = try build(pages, mode: mode, in: staging, progress: progress, compressionTarget: compressionTarget)
            for file in outputs {
                try check(progress)
                let target = folder.appendingPathComponent(file.lastPathComponent)
                try files.moveItem(at: file, to: target)
                published.append(target)
            }
            try check(progress)
            complete = true
            progress.completedUnitCount = progress.totalUnitCount
            return published
        } catch is CancellationError {
            throw CancellationError()
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.write
        }
    }

    private static func build(_ pages: [PDFLeaf], mode: PDFOutput, in folder: URL, progress: Progress,
                              compressionTarget: Int) throws -> [URL] {
        var sources = [URL: PDFDocument]()
        let combined = PDFDocument()
        var compressionSource: URL?
        var preserveOriginal = false
        var results: [URL] = []
        var text = ""
        var foundText = false
        var failedRecognition = false
        var searchSamples: [PDFSearch.Probe?] = []
        // PDFPage draws lazily. Keep temporary OCR source documents alive
        // through the combined write, including pages from an autoreleasepool.
        var layers: [PDFDocument] = []
        defer { withExtendedLifetime(layers) {} }
        progress.totalUnitCount = Int64(pages.count + 1)
        progress.completedUnitCount = 0
        for (position, leaf) in pages.enumerated() {
            try check(progress)
            let document = try sources[leaf.file] ?? openForEditing(leaf.file)
            sources[leaf.file] = document
            guard (0..<document.pageCount).contains(leaf.index), let source = document.page(at: leaf.index) else {
                throw Failure.missingPage(position + 1)
            }
            if mode == .images {
                guard try PDFTextVisibility.isUncovered(source) else { throw Failure.covered(position + 1) }
                let file = folder.appendingPathComponent(String(format: "第%03d页.png", position + 1))
                try autoreleasepool {
                    guard let ref = source.pageRef,
                          let image = PDFRaster.png.render(ref, rotation: leaf.rotation) else {
                        throw Failure.render(position + 1)
                    }
                    try check(progress)
                    guard PDFRaster.writePNG(image, to: file) else { throw Failure.write }
                }
                try check(progress)
                results.append(file)
            } else if mode == .text {
                if position > 0 { text += "\n\n" }
                switch try PDFPageText.read(source, rotation: leaf.rotation, pageNumber: position + 1) {
                case let .text(body, recognized):
                    if recognized { text += "（第 \(position + 1) 页，\(PDFPageText.notice)）\n" }
                    text += body
                    foundText = true
                case .blank:
                    text += "（第 \(position + 1) 页未识别到文字。）"
                case .unavailable:
                    text += "（第 \(position + 1) 页未能完成文字识别。）"
                    failedRecognition = true
                }
            } else if mode == .searchable {
                let (page, sample, layer) = try autoreleasepool {
                    try PDFSearch.page(source, rotation: leaf.rotation, position: position + 1,
                                       in: folder, progress: progress)
                }
                if let layer { layers.append(layer) }
                combined.insert(page, at: combined.pageCount)
                searchSamples.append(sample)
            } else {
                if position == 0, mode == .compressed, document.pageCount == pages.count,
                   pages.enumerated().allSatisfy({
                       $0.element.file == leaf.file && $0.element.index == $0.offset && $0.element.rotation == 0
                   }) {
                    compressionSource = leaf.file
                }
                // A PDFPage copy or a PDFKit rewrite can lose an annotation's appearance.
                // Check the source before either operation, including for staged workflow inputs.
                if try !PDFTextVisibility.isUncovered(source) {
                    guard compressionSource != nil else { throw Failure.covered(position + 1) }
                    preserveOriginal = true
                }
                // A whole-file compression can write the source document to
                // staging directly. Avoid a second 500-page object graph and
                // compare the result with the actual input text.
                if compressionSource != nil {
                    progress.completedUnitCount = Int64(position + 1)
                    continue
                }
                // A new page per occurrence keeps independently rotated duplicates independent.
                guard let page = source.copy() as? PDFPage else { throw Failure.missingPage(position + 1) }
                page.rotation = ((source.rotation % 360) + leaf.rotation + 360) % 360
                if mode == .split {
                    let single = PDFDocument()
                    single.insert(page, at: 0)
                    let file = folder.appendingPathComponent(String(format: "第%03d页.pdf", position + 1))
                    guard try write(single, to: file, progress: progress) else { throw Failure.write }
                    results.append(file)
                } else {
                    combined.insert(page, at: combined.pageCount)
                }
            }
            progress.completedUnitCount = Int64(position + 1)
        }
        try check(progress)
        switch mode {
        case .split, .images:
            return results
        case .text:
            guard foundText else { throw failedRecognition ? Failure.recognition : Failure.noText }
            let file = folder.appendingPathComponent("提取文字.txt")
            try text.write(to: file, atomically: true, encoding: .utf8)
            return [file]
        case .combined:
            let file = folder.appendingPathComponent("合并.pdf")
            guard try write(combined, to: file, progress: progress) else { throw Failure.write }
            return [file]
        case .searchable:
            guard searchSamples.contains(where: { $0 != nil }) else { throw Failure.noText }
            let file = folder.appendingPathComponent("可搜索.pdf")
            // A default PDFKit re-write may strip the native OCR layer.
            // Check the persisted search terms on their exact pages after it.
            guard combined.write(to: file, withOptions: [.saveTextFromOCROption: true]) else {
                throw Failure.write
            }
            try check(progress)
            try PDFSearch.verify(file, samples: searchSamples, progress: progress)
            return [file]
        case .compressed:
            if preserveOriginal, let original = compressionSource {
                let file = folder.appendingPathComponent("优化.pdf")
                try FileManager.default.copyItem(at: original, to: file)
                return [file]
            }
            let input = compressionSource.flatMap { sources[$0] } ?? combined
            return [try compress(input, original: compressionSource, in: folder, progress: progress, target: compressionTarget)]
        }
    }

    private static func compress(_ document: PDFDocument, original: URL?, in folder: URL, progress: Progress,
                                 target: Int) throws -> URL {
        func size(_ file: URL) throws -> Int {
            guard let value = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, value > 0 else { throw Failure.write }
            return value
        }
        let regular = folder.appendingPathComponent("整理.pdf")
        // Retain the input as a candidate only for a whole, unedited file.
        // PDFKit can write a valid PDF with a partially lost text layer.
        var best = original
        func consider(_ url: URL, options: [PDFDocumentWriteOption: Any]? = nil) throws {
            guard try write(document, to: url, options: options, progress: progress, preserveText: true) else { return }
            if let current = best, try size(current) <= size(url) { return }
            best = url
        }
        try consider(regular)
        // Screen optimization can shrink even a tiny diagram on a text
        // page. For a byte target only PageEngine's checked scan pass may
        // reduce resolution. Leave automatic optimization independent.
        if #available(iOS 16.4, macOS 13.4, *), target == 0 {
            try consider(folder.appendingPathComponent("图像优化.pdf"), options: [
                .optimizeImagesForScreenOption: true, .saveImagesAsJPEGOption: true
            ])
        }
        try check(progress)
        guard let best else { throw Failure.write }
        let output = folder.appendingPathComponent("优化.pdf")
        if best == original {
            try FileManager.default.copyItem(at: best, to: output)
        } else {
            try FileManager.default.moveItem(at: best, to: output)
        }
        return output
    }

    private static func write(_ document: PDFDocument, to file: URL, options: [PDFDocumentWriteOption: Any]? = nil,
                              progress: Progress, preserveText: Bool = false) throws -> Bool {
        try check(progress)
        guard document.write(to: file, withOptions: options),
              let result = PDFDocument(url: file), result.pageCount == document.pageCount else { return false }
        for index in 0..<result.pageCount {
            try check(progress)
            let intact = try autoreleasepool {
                guard let before = document.page(at: index), let after = result.page(at: index) else { return false }
                if preserveText {
                    let source = before.string, saved = after.string
                    guard before.numberOfCharacters == 0 || (source != nil && after.numberOfCharacters > 0),
                          after.numberOfCharacters == 0 || saved != nil else { return false }
                    return try CompressionPolicy.sameWords(source ?? "", saved ?? "", progress: progress)
                }
                return before.numberOfCharacters == 0 || after.numberOfCharacters > 0
            }
            guard intact else { return false }
        }
        return true
    }

    static func check(_ progress: Progress) throws {
        try Task.checkCancellation()
        if progress.isCancelled { throw CancellationError() }
    }
}
#endif
