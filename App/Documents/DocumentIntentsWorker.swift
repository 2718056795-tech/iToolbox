#if STANDALONE || targetEnvironment(simulator)
import AppIntents
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Shortcuts can launch the app without a window or a document library.
/// Keep PDFKit, Vision and ImageIO work serial, off the main actor, and
/// independent of any open editor or foreground progress session.
actor DocumentIntentWorker {
    static let shared = DocumentIntentWorker()
    static let byteLimit = 32 * 1024 * 1024
    static let textLimit = 2 * 1024 * 1024
    private static let tooManyPages = DocumentIssue(
        "快捷指令一次最多合并 100 页。", "Shortcuts can merge up to 100 pages at a time.")

    enum Operation: Sendable {
        case merge, text, images

        func validate(count: Int) throws {
            switch self {
            case .merge where !(2...10).contains(count):
                throw DocumentIssue("请选择 2–10 个 PDF 文件。", "Choose 2–10 PDF files.")
            case .text where count != 1:
                throw DocumentIssue("请选择一个 PDF 文件。", "Choose one PDF file.")
            case .images where !(1...10).contains(count):
                throw DocumentIssue("请选择 1–10 张静态图片。", "Choose 1–10 still images.")
            default: break
            }
        }
    }

    func run(_ operation: Operation, files: [IntentFile]) throws -> IntentFile {
        try Task.checkCancellation()
        try operation.validate(count: files.count)
        do {
            let stage = try DocumentHandoff()
            defer { withExtendedLifetime(stage) {} }
            let urls = try stageInputs(files, pdf: operation != .images, in: stage)
            let result: IntentFile
            switch operation {
            case .merge:
                result = try merge(urls, in: stage.folder)
            case .text:
                result = try extract(urls[0])
            case .images:
                result = try compose(urls, in: stage.folder)
            }
            try Task.checkCancellation()
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch let issue as DocumentIssue {
            try Task.checkCancellation()
            throw issue
        } catch let problem as PDFProcessor.Failure {
            try Task.checkCancellation()
            switch problem {
            case .locked, .copyRestricted, .encrypted, .assemblyRestricted, .changesRestricted:
                throw DocumentIssue("PDF 已锁定或权限不足，请选择允许此操作的副本。",
                                    "This PDF is locked or restricts this action. Choose a permitted copy.")
            case .covered(let page):
                throw DocumentIssue("第 \(page) 页的批注或表单可能遮挡内容，请使用已核对的扁平化副本。",
                                    "Page \(page) may be covered by an annotation or form. Use a verified flattened copy.")
            case .limit:
                throw Self.tooManyPages
            case .write:
                throw DocumentIssue.write
            default:
                throw DocumentIssue("无法读取所有 PDF 页面，请检查文件是否完整。",
                                    "Could not read every PDF page. Check the file for damage.")
            }
        } catch {
            // Provider errors can contain paths. Do not disclose them to other actions.
            try Task.checkCancellation()
            throw DocumentIssue("请先下载原件，检查本机空间，再重新选取文件。",
                                "Download the original, check local storage, and select the file again.")
        }
    }

    private func stageInputs(_ files: [IntentFile], pdf: Bool, in stage: DocumentHandoff) throws -> [URL] {
        var remaining = Self.byteLimit
        return try files.map { file in
            try Task.checkCancellation()
            let url: URL
            if let source = file.fileURL {
                url = try stage.snapshot(source, pdf: pdf, remaining: remaining)
            } else {
                let data = file.data
                guard !data.isEmpty else { throw DocumentIssue.invalid }
                guard data.count <= remaining else { throw DocumentHandoff.tooLarge }
                url = stage.folder.appending(path: UUID().uuidString).appendingPathExtension(pdf ? "pdf" : "dat")
                try data.write(to: url, options: [.withoutOverwriting, .completeFileProtection])
            }
            let bytes = try url.bytes()
            guard bytes <= remaining else { throw DocumentHandoff.tooLarge }
            remaining -= bytes
            return url
        }
    }

    private func merge(_ urls: [URL], in folder: URL) throws -> IntentFile {
        var pages = [PDFLeaf]()
        for url in urls {
            try Task.checkCancellation()
            let next = try PDFProcessor.inspect(url, name: url.lastPathComponent)
            guard next.count <= 100 - pages.count else { throw Self.tooManyPages }
            pages += next
        }
        let outputs = try PDFProcessor.export(
            pages, as: .combined, to: folder, progress: Progress(totalUnitCount: Int64(pages.count + 1)))
        guard let output = outputs.first else { throw DocumentIssue.write }
        return try pdfResult(output, pages: pages.count, name: tr("合并.pdf", "Merged.pdf"))
    }

    private func compose(_ urls: [URL], in folder: URL) throws -> IntentFile {
        for url in urls {
            try Task.checkCancellation()
            // ImageIO can also open PDFs, animations and multi-page TIFFs.
            // Never silently take the first frame of one of those files.
            guard let source = ImageFileSource.open(url),
                  CGImageSourceGetCount(source) == 1 else {
                throw DocumentIssue("请选择可读取的单张静态图片。", "Choose readable, single-frame still images.")
            }
        }
        let output = folder.appending(path: "Images.pdf")
        try Imaging.render(urls, paper: .a4, horizontal: false, edge: 2048, quality: 0.9,
                           to: output, progress: Progress(totalUnitCount: Int64(urls.count)))
        return try pdfResult(output, pages: urls.count, name: tr("图片.pdf", "Images.pdf"))
    }

    private func pdfResult(_ url: URL, pages: Int, name: String) throws -> IntentFile {
        try Task.checkCancellation()
        let count = try url.bytes()
        guard count <= Self.byteLimit else { throw DocumentHandoff.tooLarge }
        try DocumentDisk.verify(url, pages: pages)
        // Return owned bytes. The protected staging folder is gone by the
        // time Shortcuts asks for this file, including on a cold launch.
        let data = try Data(contentsOf: url)
        guard data.count == count else { throw DocumentIssue.write }
        return IntentFile(data: data, filename: name, type: .pdf)
    }

    private func extract(_ url: URL) throws -> IntentFile {
        let document = try PDFProcessor.openForCopying(url)
        guard document.pageCount <= 10 else {
            throw DocumentIssue("快捷指令一次最多提取 10 页文字。", "Shortcuts can extract up to 10 pages at a time.")
        }
        var data = Data()
        var found = false
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw PDFProcessor.Failure.missingPage(index + 1) }
                let number = index + 1
                let body: String
                switch try PDFPageText.read(page, pageNumber: number) {
                case let .text(text, recognized):
                    body = recognized ? tr("（第 \(number) 页，本机识别，请核对。）\n",
                                           "(Page \(number), on-device OCR. Check the result.)\n") + text : text
                    found = true
                case .blank:
                    body = tr("（第 \(number) 页未识别到文字。）", "(No text detected on page \(number).)")
                case .unavailable:
                    throw DocumentIssue("第 \(number) 页文字识别失败，请在应用内检查该页。",
                                        "OCR failed on page \(number). Check the page in the app.")
                }
                if index > 0 { data.append(contentsOf: "\n\n".utf8) }
                guard body.utf8.count <= Self.textLimit - data.count else {
                    throw DocumentIssue("文字超过 2 MiB，请分段提取。", "Text exceeds 2 MiB. Extract fewer pages.")
                }
                data.append(contentsOf: body.utf8)
            }
        }
        guard found else { throw DocumentIssue("没有识别到文字。", "No text was detected.") }
        return IntentFile(data: data, filename: tr("提取文字.txt", "Extracted.txt"), type: .plainText)
    }
}
#endif
