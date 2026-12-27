import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers

enum DocumentTool: String, CaseIterable, Identifiable, Codable {
    case compose, compress, merge, split, png, jpg, extractText, word, searchable, ocr, rename, store, zip, unzip, long,
        pages, crop, watermark, sign, redact, cards, ink, filter, table,
        insertBlank, runningTitle, nUp, uniformPaper, monochrome, oddEven, barcodes

    static let pageLayoutTools: [DocumentTool] = [
        .insertBlank, .runningTitle, .nUp, .uniformPaper, .monochrome, .oddEven
    ]
    var id: String { rawValue }
    var info: (String, String, String) {
        switch self {
        case .long: return ("PDF 转长图", "PDF to long image", "rectangle.portrait")
        case .pages: return ("整理与提取页面", "Organize pages", "rectangle.grid.2x2")
        case .insertBlank: return ("插入空白页", "Insert blank pages", "doc.badge.plus")
        case .runningTitle: return ("页眉与页脚", "Headers and footers", "rectangle.topthird.inset.filled")
        case .nUp: return ("多页合一", "Multiple pages per sheet", "rectangle.split.2x2")
        case .uniformPaper: return ("统一页面尺寸", "Resize pages", "arrow.up.left.and.arrow.down.right")
        case .monochrome: return ("PDF 黑白化", "Black and white PDF", "circle.lefthalf.filled")
        case .oddEven: return ("奇偶页分离", "Split odd and even pages", "rectangle.split.2x1")
        case .barcodes: return ("识别二维码与条码", "Read QR codes and barcodes", "qrcode.viewfinder")
        case .crop: return ("裁剪页边", "Crop margins", "crop")
        case .watermark: return ("添加水印", "Watermark", "drop")
        case .redact: return ("涂黑脱敏", "Redact PDF", "eye.slash")
        case .sign: return ("手写签名", "Sign PDF", "signature")
        case .cards: return ("证件排版与水印", "ID on A4", "person.text.rectangle")
        case .ink: return ("提取透明签名", "Extract signature", "pencil.tip.crop.circle")
        case .filter: return ("扫描增强", "Clean scans", "camera.filters")
        case .table: return ("表格转 Excel、Word", "Table to Excel or Word", "tablecells")
        case .compose: return ("图片转 PDF", "Images to PDF", "photo.stack")
        case .compress: return ("指定大小压缩", "Compress PDF", "arrow.down.right.and.arrow.up.left")
        case .merge: return ("合并 PDF", "Merge PDFs", "doc.on.doc")
        case .split: return ("逐页拆分", "Split PDF", "scissors")
        case .png: return ("PDF 转 PNG", "PDF to PNG", "photo")
        case .jpg: return ("PDF 转 JPG", "PDF to JPG", "photo.on.rectangle")
        case .word: return ("PDF 转 Word", "PDF to Word · DOCX", "doc.text")
        case .extractText: return ("PDF 转文字", "PDF to text", "text.alignleft")
        case .searchable: return ("可搜索 PDF", "Searchable PDF", "doc.text.magnifyingglass")
        case .ocr: return ("图片识字", "Image to text", "text.viewfinder")
        case .rename: return ("批量重命名", "Batch rename", "character.cursor.ibeam")
        case .zip: return ("压缩为 ZIP", "Create ZIP", "archivebox")
        case .unzip: return ("解压 ZIP", "Extract ZIP", "doc.zipper")
        case .store: return ("导入文件", "Import files", "folder.badge.plus")
        }
    }
    var name: String { tr(info.0, info.1) }
    var symbol: String { info.2 }
    var importFormat: ImportFormat {
        switch self {
        case .compose, .ocr, .cards, .filter, .ink: return .images
        case .table, .barcodes: return .tableSources
        case .store, .rename, .zip: return .localFiles
        case .unzip: return .zipArchive
        default: return .pdf
        }
    }
    var types: [UTType] { importFormat.contentTypes }
    var acceptsPhotos: Bool { types.contains(.image) || types.contains(.data) }
}
struct DocumentStep: Codable, Identifiable {
    var id = UUID()
    var tool: DocumentTool
    var paper: Paper = .a4
    var horizontal = false
    var target = 0
    var text = ""
    var mark = Mark()
    var margin = 0.05
    var crop: DocumentCrop?
    var redactManual = false
    var redactX = 0.12
    var redactY = 0.18
    var redactW = 0.42
    var redactH = 0.06
    var page = 1
    var ink: Data?
    var style: ScanStyle = .original
    var correctPerspective = false
    var range = ""
    var wordMode: WordMode?
    var layout = PrintLayoutSettings()
    var sequenceStart = 1

    init(tool: DocumentTool, paper: Paper = .a4, horizontal: Bool = false, target: Int = 0, text: String = "",
         mark: Mark = Mark(), margin: Double = 0.05, crop: DocumentCrop? = nil, redactManual: Bool = false,
         redactX: Double = 0.12, redactY: Double = 0.18, redactW: Double = 0.42, redactH: Double = 0.06,
         page: Int = 1, ink: Data? = nil, style: ScanStyle = .original, range: String = "", wordMode: WordMode? = nil,
         layout: PrintLayoutSettings = .init(), sequenceStart: Int = 1, correctPerspective: Bool = false) {
        self.tool = tool
        self.paper = paper
        self.horizontal = horizontal
        self.target = target
        self.text = text
        self.mark = mark
        self.margin = margin
        self.crop = crop
        self.redactManual = redactManual
        self.redactX = redactX
        self.redactY = redactY
        self.redactW = redactW
        self.redactH = redactH
        self.page = page
        self.ink = ink
        self.style = style
        self.correctPerspective = correctPerspective
        self.range = range
        self.wordMode = wordMode
        self.layout = layout
        self.sequenceStart = sequenceStart
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        tool = try box.decode(DocumentTool.self, forKey: .tool)
        paper = try box.decodeIfPresent(Paper.self, forKey: .paper) ?? .a4
        horizontal = try box.decodeIfPresent(Bool.self, forKey: .horizontal) ?? false
        target = try box.decodeIfPresent(Int.self, forKey: .target) ?? 0
        text = try box.decodeIfPresent(String.self, forKey: .text) ?? ""
        mark = try box.decodeIfPresent(Mark.self, forKey: .mark) ?? Mark()
        margin = try box.decodeIfPresent(Double.self, forKey: .margin) ?? 0.05
        crop = try box.decodeIfPresent(DocumentCrop.self, forKey: .crop)
        redactManual = try box.decodeIfPresent(Bool.self, forKey: .redactManual) ?? false
        redactX = try box.decodeIfPresent(Double.self, forKey: .redactX) ?? 0.12
        redactY = try box.decodeIfPresent(Double.self, forKey: .redactY) ?? 0.18
        redactW = try box.decodeIfPresent(Double.self, forKey: .redactW) ?? 0.42
        redactH = try box.decodeIfPresent(Double.self, forKey: .redactH) ?? 0.06
        page = try box.decodeIfPresent(Int.self, forKey: .page) ?? 1
        ink = try box.decodeIfPresent(Data.self, forKey: .ink)
        style = try box.decodeIfPresent(ScanStyle.self, forKey: .style) ?? .original
        correctPerspective = try box.decodeIfPresent(Bool.self, forKey: .correctPerspective) ?? false
        range = try box.decodeIfPresent(String.self, forKey: .range) ?? ""
        wordMode = try box.decodeIfPresent(WordMode.self, forKey: .wordMode)
        layout = try box.decodeIfPresent(PrintLayoutSettings.self, forKey: .layout) ?? .init()
        sequenceStart = try box.decodeIfPresent(Int.self, forKey: .sequenceStart) ?? 1
    }
}
protocol ProcessingNode {
    var tool: DocumentTool { get }
    func run(_ files: [URL], in folder: URL, progress: Progress) async throws -> DocumentProduct
}
extension DocumentStep: ProcessingNode {
    func run(_ files: [URL], in folder: URL, progress: Progress) async throws -> DocumentProduct {
        try PDFProcessor.check(progress)
        guard !files.isEmpty else { throw DocumentIssue.invalid }
        switch tool {
        case .insertBlank, .runningTitle, .nUp, .uniformPaper, .monochrome, .oddEven:
            return try PrintLayoutEngine.run(files, step: self, in: folder, progress: progress)
        case .barcodes:
            return try BarcodeReader.run(files, in: folder, progress: progress)
        case .word:
            var product = try WordExport.convert(files, mode: wordMode ?? .text, into: folder, progress: progress)
            product.baseline = files.count == 1 ? files[0] : nil
            return product
        case .cards:
            return DocumentProduct(files: try PhotoEngine.cards(files, step: self, folder: folder, progress: progress))
        case .filter, .ink:
            return DocumentProduct(
                files: try PhotoEngine.filtered(files, step: self, folder: folder, progress: progress))
        case .table:
            let review = try await TableReader().batch(files, progress: progress)
            return DocumentProduct(files: [], tables: review)
        case .pages:
            var book = PDFBook()
            for file in files { try book.append(PDFProcessor.inspect(file, name: file.lastPathComponent)) }
            if !range.isEmpty { try book.select(range) }
            return DocumentProduct(files: [], book: book)
        case .long, .png, .jpg:
            return DocumentProduct(files: try PDFImageExport.run(files, format: tool, in: folder, progress: progress))
        case .crop, .watermark, .sign, .redact:
            var results = [URL]()
            var completed = false
            defer { if !completed { results.forEach(DocumentDisk.clean) } }
            for (i, file) in files.enumerated() {
                try PDFProcessor.check(progress)
                _ = try PDFProcessor.inspect(file, name: file.lastPathComponent)
                guard let doc = PDFDocument(url: file) else { throw DocumentIssue.invalid }
                let target = try DocumentDisk.available(folder, "Output-\(i+1)", "pdf")
                results.append(target)
                progress.totalUnitCount = Int64(doc.pageCount)
                progress.completedUnitCount = 0
                if tool == .redact {
                    try PageEngine.redact(doc, step: self, to: target, progress: progress)
                } else {
                    try PageEngine.modify(doc, step: self, to: target, progress: progress)
                }
            }
            try PDFProcessor.check(progress)
            completed = true
            return DocumentProduct(files: results)
        case .unzip:
            return try ArchiveEngine.unpack(files, into: folder, progress: progress)
        case .zip:
            return DocumentProduct(
                files: try ArchiveEngine.run(files, into: folder, extract: false, progress: progress))
        case .store, .rename:
            for file in files { try DocumentDisk.verify(file) }
            return DocumentProduct(files: files)
        case .compose:
            let stage = style != .original || correctPerspective
                ? try DocumentDisk.directory(folder.appending(path: UUID().uuidString)) : nil
            defer { if let stage { DocumentDisk.clean(stage) } }
            let inputs = try stage.map {
                try PhotoEngine.filtered(files, step: self, folder: $0, progress: progress)
            } ?? files
            progress.completedUnitCount = 0
            return try Imaging.compose(
                inputs, paper: paper, horizontal: horizontal, target: target, folder: folder, progress: progress)
        case .ocr:
            var body = [String]()
            let pages = try ImageFileSource.documentPages(files, limit: PDFBook.limit)
            progress.totalUnitCount = Int64(pages.count)
            for file in pages {
                try PDFProcessor.check(progress)
                let lines = try autoreleasepool { () throws -> [String] in
                    guard let image = try Imaging.decode(file, edge: 3000).cgImage else { throw DocumentIssue.invalid }
                    return try PDFPageText.recognize(image).map(\.text)
                }
                guard !lines.isEmpty else { throw PDFProcessor.Failure.noText }
                body.append(lines.joined(separator: "\n"))
                progress.completedUnitCount += 1
            }
            let outputs = try PhotoEngine.stagedOutputs(in: folder, progress: progress) { stage in
                let url = stage.appending(path: "OCR.txt")
                try body.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
                try DocumentDisk.verify(url)
                return [url]
            }
            return DocumentProduct(files: outputs)
        default:
            var output = [URL]()
            var leaves = [PDFLeaf]()
            var before = 0
            var after = 0
            var misses = 0
            for file in files {
                let pages = try PDFProcessor.inspect(file, name: file.lastPathComponent)
                if tool == .merge {
                    guard pages.count <= PDFBook.limit - leaves.count else { throw PDFProcessor.Failure.limit }
                    leaves += pages
                    continue
                }
                let part = try DocumentDisk.directory(folder.appending(path: UUID().uuidString))
                let mode: PDFOutput
                switch tool {
                case .split: mode = .split
                case .extractText: mode = .text
                case .searchable: mode = .searchable
                case .compress: mode = .compressed
                default: throw DocumentIssue.invalid
                }
                var results = try PDFProcessor.export(pages, as: mode, to: part, progress: progress)
                if tool == .compress {
                    results[0] = try PageEngine.optimize(file, initial: results[0], target: target, progress: progress)
                    if target > 0, try results[0].bytes() > target { misses += 1 }
                }
                output += results
                before += try file.bytes()
                for url in results { after += try url.bytes() }
            }
            if tool == .merge {
                output = try PDFProcessor.export(leaves, as: .combined, to: folder, progress: progress)
            }
            if tool == .compress {
                return DocumentProduct(
                    files: output, baseline: files.count == 1 ? files[0] : nil, before: before, after: after,
                    target: target, misses: misses)
            }
            return DocumentProduct(files: output)
        }
    }
}
