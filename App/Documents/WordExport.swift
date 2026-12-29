import PDFKit
import UIKit

enum WordMode: String, Codable, CaseIterable {
    case mixed, text, ocr, layout
    var title: String {
        switch self {
        case .mixed: return tr("图文混排", "Text and graphics")
        case .text: return tr("仅文字", "Text only")
        case .ocr: return tr("整页识字", "OCR all pages")
        case .layout: return tr("整页图片", "Page images")
        }
    }
}

enum WordExport {
    static func convert(_ inputs: [URL], mode: WordMode, into folder: URL, progress: Progress,
                        strictVisibility: Bool = true) throws -> DocumentProduct
    {
        var outputs = [URL]()
        var finished = false
        defer {
            if !finished { for url in outputs { DocumentDisk.clean(url) } }
        }
        guard !inputs.isEmpty else { throw DocumentIssue.invalid }
        var recognized = 0
        var blank = 0
        var imagePages = 0
        var partialPages = 0
        var protectedNumbers = false
        var editablePages = 0
        var hasAnnotationsOrForms = false
        var fallbackReasons = Set<PDFWordDirect.FallbackReason>()
        var quality = WordQualityReport()
        for source in inputs {
            try PDFProcessor.check(progress)
            let url = try DocumentDisk.available(folder, source.stem, "docx", generated: true)
            let clipProof = PDFWordClipProof(source: source)
            quality = try WordDocument.write(to: url, cumulative: quality) { writer in
                try PDFProcessor.forEachTextPage(source, progress: progress) { index, page in
                    try autoreleasepool {
                        try PDFProcessor.check(progress)
                        if strictVisibility || mode != .mixed {
                            try PDFWordVisibility.checkOverlays(page, index: index)
                        } else if (try? PDFTextVisibility.isUncovered(page)) == false {
                            hasAnnotationsOrForms = true
                        }
                        if mode == .mixed {
                            let points = try PageEngine.dimensions(page)
                            if !strictVisibility {
                                switch try PDFWordDirect.convertPage(page, points: points) {
                                case .editable(let mixed):
                                    editablePages += 1
                                    try PDFProcessor.check(progress)
                                    try writer.append(mixed: mixed)
                                case .imageOnly(let flat, let reason):
                                    imagePages += 1
                                    fallbackReasons.insert(reason)
                                    try PDFProcessor.check(progress)
                                    try writer.append(mixed: flat)
                                }
                            } else {
                                var askedForProof = false
                                let native = try PDFTextVisibility.useNativeText(page) {
                                    askedForProof = true
                                    return try clipProof.isUnchanged(page)
                                }
                                var lines = native ? try PDFWordLines.read(page, points: points) ?? [] : []
                                // Recover only when the scanner stopped at a clip
                                // or ink proof. Paint that covers a glyph still
                                // keeps the whole page as an image.
                                if !native, askedForProof, lines.isEmpty, page.numberOfCharacters > 0 {
                                    lines = try clipProof.visibleText(page, points: points)
                                }
                                if lines.contains(where: { $0.preservedInk != nil }) { protectedNumbers = true }
                                try PDFProcessor.check(progress)
                                // Render once, after the clip comparison releases its temporary buffers.
                                guard let ref = page.pageRef,
                                      let artwork = PDFRaster.png.render(ref, transparent: native || !lines.isEmpty)
                                else { throw PDFProcessor.Failure.render(index + 1) }
                                let shapes = lines.isEmpty ? [] : (try? PDFWordVectors.extract(page, points: points)) ?? []
                                let mixed = try PDFWordArtwork.compose(artwork, points: points, lines: lines,
                                                                      shapes: shapes)
                                if mixed.lines.isEmpty {
                                    imagePages += 1
                                } else {
                                    editablePages += 1
                                    if mixed.lines.count < lines.count { partialPages += 1 }
                                }
                                try PDFProcessor.check(progress)
                                try writer.append(mixed: mixed)
                            }
                        } else if mode == .layout {
                            guard let ref = page.pageRef, let raster = PDFRaster.png.render(ref),
                                let data = UIImage(cgImage: raster).jpegData(compressionQuality: 0.92)
                            else { throw PDFProcessor.Failure.render(index + 1) }
                            try writer.append(jpeg: data, points: PageEngine.dimensions(page))
                        } else {
                            let value: PDFPageText
                            if mode == .ocr {
                                guard let ref = page.pageRef, let lines = try PDFPageText.recognize(ref, rotation: 0)
                                else {
                                    throw PDFProcessor.Failure.recognition
                                }
                                value =
                                    lines.isEmpty
                                    ? .blank : .text(lines.map(\.text).joined(separator: "\n"), recognized: true)
                            } else {
                                value = try PDFPageText.read(page, pageNumber: index + 1)
                            }
                            switch value {
                            case .text(let text, let ocr):
                                if ocr { recognized += 1 }
                                try writer.append(text: text)
                            case .blank:
                                blank += 1
                                try writer.append(text: "")
                            case .unavailable: throw PDFProcessor.Failure.recognition
                            }
                        }
                        try PDFProcessor.check(progress)
                    }
                }
            }
            outputs.append(url)
            try PDFProcessor.check(progress)
            try DocumentDisk.verify(url)
        }
        var result = DocumentProduct(files: outputs)
        if mode == .mixed {
            var note = tr("可编辑文字 \(editablePages) 页，整页图片 \(imagePages) 页。",
                          "Pages with editable text: \(editablePages). Image-only pages: \(imagePages).")
            if partialPages > 0 {
                note += tr("其中 \(partialPages) 页的部分文字保留在图片中。",
                           " Some text remains in graphics on \(partialPages) pages.")
            }
            if protectedNumbers {
                note += tr("部分数字附近有无法解码的字符，已保留原图，请对照原件。",
                           " Some numbers remain in the image because nearby characters could not be decoded.")
            }
            if hasAnnotationsOrForms {
                note += tr("原件含批注或表单，请对照原 PDF 核对显示内容。",
                           " Source includes annotations or forms; verify against the original PDF.")
            }
            if imagePages > 0 {
                if fallbackReasons.contains(.invisibleTextOnly) {
                    note += tr("检测到仅含不可见文字层（疑似 OCR 扫描件），需要编辑文字请选择「整页识字」。",
                               " Invisible text layer detected (likely scanned OCR). Use OCR all pages to edit text.")
                } else if fallbackReasons.contains(.noTextLayer) {
                    note += tr("未检测到可选文字层（扫描件或转曲页面），需要编辑文字请选择「整页识字」。",
                               " No selectable text layer found. Use OCR all pages to edit scanned text.")
                } else if strictVisibility {
                    note += tr("严格防隐字校验未通过，可关闭「严格防隐字校验」重试，或改用「整页识字」。",
                               " Strict visibility check kept pages as images; turn off strict check or use OCR all pages.")
                } else {
                    note += tr("需要编辑扫描件文字时请选择「整页识字」。", " Use OCR all pages to edit scanned text.")
                }
            } else {
                note += tr("请核对图文位置、列对齐和数字。", " Check placement, columns and numbers.")
            }
            result.notice = note
            result.quality = quality
        } else if mode == .layout {
            result.notice = tr("每页为一张图片，无法逐字编辑。", "Pages are images without editable text.")
        } else {
            result.notice = tr(
                "可编辑正文 · 识字 \(recognized) 页 · 无文字 \(blank) 页。请核对字序与数字。",
                "Editable text · OCR \(recognized) pages · No text on \(blank) pages. Check order and numbers.")
        }
        finished = true
        return result
    }
}
