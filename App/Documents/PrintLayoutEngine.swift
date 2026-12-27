import PDFKit
import UIKit

enum PrintLayoutEngine {
    static func run(_ files: [URL], step: DocumentStep, in folder: URL, progress: Progress,
                    pageSources: PageSources = .init()) throws -> DocumentProduct {
        try PDFProcessor.check(progress)
        guard !files.isEmpty, folder.isFileURL else { throw DocumentIssue.invalid }
        let operation: PrintLayout.Operation
        switch step.tool {
        case .insertBlank: operation = .insertBlank
        case .runningTitle: operation = .runningTitle
        case .nUp: operation = .nUp
        case .uniformPaper: operation = .uniformPaper
        case .monochrome: operation = .monochrome
        case .oddEven: operation = .oddEven
        default: throw DocumentIssue.invalid
        }

        // The caller owns the job directory. Never replace a sibling file,
        // and keep a failed batch out of the preview, including earlier PDFs.
        let stage = try DocumentDisk.directory(folder.appending(path: UUID().uuidString))
        var complete = false
        defer { if !complete { DocumentDisk.clean(stage) } }
        var product = DocumentProduct(files: [])
        var imagePages = 0
        var oddOnly = 0
        progress.completedUnitCount = 0
        progress.totalUnitCount = Int64(files.count) * 3
        for (number, file) in files.enumerated() {
            try PDFProcessor.check(progress)
            do {
                try autoreleasepool {
                    let document = try PDFProcessor.openForEditing(file)
                    guard document.pageCount <= PDFBook.limit else { throw PDFProcessor.Failure.limit }
                    let check = Progress(totalUnitCount: Int64(document.pageCount))
                    progress.addChild(check, withPendingUnitCount: 1)
                    let sources = try inspect(document, file: file, progress: check)
                    let outputs = try PrintLayout.plan(operation, pages: sources.map(\.size), settings: step.layout)
                    let sheets = outputs.reduce(0) { $0 + $1.sheets.count }
                    let job = Progress(totalUnitCount: Int64(2 * sheets))
                    progress.addChild(job, withPendingUnitCount: 2)
                    let renderer = PrintLayoutRenderer(document: document, sources: sources, settings: step.layout,
                                                       monochrome: operation == .monochrome, progress: job)
                    if operation == .oddEven && step.layout.parity == .both && document.pageCount == 1 {
                        oddOnly += 1
                    }
                    for output in outputs {
                        try PDFProcessor.check(job)
                        let label: String
                        switch output.part {
                        case .document: label = step.tool.name
                        case .odd: label = tr("奇数页", "Odd pages")
                        case .even: label = tr("偶数页", "Even pages")
                        }
                        let name = String(format: "%03d-", number + 1) + label + ".pdf"
                        let url = stage.appendingPathComponent(name)
                        let proof = try renderer.write(output.sheets, to: url)
                        try renderer.verify(output.sheets, at: url, against: proof)
                        imagePages += proof.imagePages
                        product.files.append(url)
                        if pageSources.pages[file] != nil {
                            product.pageSources.pages[url] = output.sheets.map { sheet in
                                sheet.placements.reduce(into: Set<URL>()) { originals, placement in
                                    originals.formUnion(pageSources.page(file, placement.index))
                                }
                            }
                        }
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try PDFProcessor.check(progress)
                let message = (error as? PrintLayout.Issue)?.message ?? error.localizedDescription
                guard files.count > 1 else { throw DocumentIssue(message, message) }
                throw DocumentIssue("第 \(number + 1) 份文件。\(message)", "File \(number + 1). \(message)")
            }
        }
        try PDFProcessor.check(progress)
        var notices = [String]()
        if imagePages > 0 {
            notices.append(tr("\(imagePages) 个原页按图像输出，原文不可选。请核对细字和浅色笔迹。",
                              "\(imagePages) source pages are images without selectable text. Check small and faint print."))
        }
        if oddOnly > 0 {
            notices.append(tr("\(oddOnly) 份单页文件只生成奇数页。", "\(oddOnly) one-page files produced odd pages only."))
        }
        if !notices.isEmpty { product.notice = notices.joined(separator: "\n") }
        complete = true
        return product
    }

    private static func inspect(_ document: PDFDocument, file: URL, progress: Progress) throws -> [PrintLayout.Source] {
        guard let raw = CGPDFDocument(file as CFURL), raw.isUnlocked, raw.numberOfPages == document.pageCount,
              let catalog = raw.catalog else { throw DocumentIssue.invalid }
        // A page's annotations do not include the whole form tree, document
        // signatures, attachments or optional content visibility settings.
        var names: CGPDFDictionaryRef?
        let attachments = CGPDFDictionaryGetDictionary(catalog, "Names", &names)
            && names.map { has($0, "EmbeddedFiles") } == true
        guard !attachments, !["AcroForm", "Perms", "Collection", "AF", "OCProperties"].contains(where: {
            has(catalog, $0)
        }) else {
            throw DocumentIssue("文档含表单、签名、附件或可选图层。请先准备内容已核对的扁平化副本。",
                                "Forms, signatures, attachments or optional layers detected. Use a reviewed, flattened copy.")
        }
        return try (0..<document.pageCount).map { index in
            try autoreleasepool {
                try PDFProcessor.check(progress)
                guard let page = document.page(at: index), let ref = page.pageRef, let dictionary = ref.dictionary else {
                    throw PDFProcessor.Failure.missingPage(index + 1)
                }
                var annotations: CGPDFArrayRef?
                let empty = CGPDFDictionaryGetArray(dictionary, "Annots", &annotations)
                    && annotations.map { CGPDFArrayGetCount($0) } == 0
                guard page.annotations.isEmpty, empty || !has(dictionary, "Annots"), !has(dictionary, "AF") else {
                    throw DocumentIssue("第 \(index + 1) 页含批注、链接、表单或附件。请先提供扁平化副本。",
                                        "Page \(index + 1) contains annotations, links, fields or attachments. Flatten a copy first.")
                }
                var unit: CGPDFReal = 1
                if has(dictionary, "UserUnit") && (!CGPDFDictionaryGetNumber(dictionary, "UserUnit", &unit) || unit != 1) {
                    throw DocumentIssue("第 \(index + 1) 页使用自定义长度单位，无法保证打印尺寸。",
                                        "Custom units on page \(index + 1) prevent reliable print sizing.")
                }
                let source = try PrintLayout.Source(media: ref.getBoxRect(.mediaBox), crop: ref.getBoxRect(.cropBox),
                                                    rotation: Int(ref.rotationAngle))
                guard source.rotation == (page.rotation % 360 + 360) % 360 else { throw PrintLayout.Issue.invalidPage }
                progress.completedUnitCount += 1
                return source
            }
        }
    }

    private static func has(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Bool {
        var object: CGPDFObjectRef?
        return CGPDFDictionaryGetObject(dictionary, key, &object)
    }
}

extension PrintLayout.Issue {
    var message: String {
        switch self {
        case .invalidPage:
            return tr("无法核对页面尺寸、裁框或旋转方向。", "Cannot verify page size, crop or rotation.")
        case .pageLimit:
            return tr("每份 PDF 输入和输出最多 \(PDFBook.limit) 页。", "Each input and output supports up to \(PDFBook.limit) pages.")
        case .insertionPoint:
            return tr("插入位置超出原文件页码范围。", "The insertion page is outside the source PDF.")
        case .invalidSettings:
            return tr("排版参数超出可用范围，请重新设置。", "Check the layout settings and try again.")
        case .emptyTitles:
            return tr("请填写页眉或页脚。", "Enter a header or footer.")
        case .titleLength:
            return tr("页眉和页脚各限一行，最多 \(PrintLayout.titleLimit) 字符。",
                      "Use one line of up to \(PrintLayout.titleLimit) characters for each header or footer.")
        case .noBody:
            return tr("文件只有一页，请关闭跳过封面。", "One page only. Turn off Skip cover.")
        case .noEvenPages:
            return tr("文件没有偶数页。", "This file has no even pages.")
        case .noSpace:
            return tr("页面空间不足，请减少边距、间距或字号。", "The page is too small. Reduce margins, spacing or type size.")
        }
    }
}
