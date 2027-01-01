import PDFKit
import SwiftUI
import UIKit

/// Stamp page numbers onto a copy. The source file is left unchanged.
enum PDFPageNumberFile {
    private struct Mark {
        let text: String
        let frame: CGRect
        let attributes: [NSAttributedString.Key: Any]

        func draw(in context: CGContext) {
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            (text as NSString).draw(at: frame.origin, withAttributes: attributes)
        }
    }

    private static func mark(_ options: PDFPageNumber.Options, index: Int, count: Int, page: CGSize) throws -> Mark? {
        guard let number = PDFPageNumber.displayNumber(pageIndex: index, pageCount: count,
            skipCover: options.skipCover, start: options.start) else { return nil }
        let last = PDFPageNumber.lastNumber(pageCount: count, skipCover: options.skipCover, start: options.start)
        let text = PDFPageNumber.label(format: options.format, number: number, total: last)
        let font = PDFPageNumber.fontSize(options.fontSize)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: font, weight: .medium),
            .foregroundColor: UIColor(white: PDFPageNumber.gray(options.ink), alpha: 1),
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        guard let frame = PDFPageNumber.frame(corner: options.corner, page: page, text: size, fontSize: font) else {
            throw DocumentIssue("第 \(index + 1) 页放不下页码，请减小字号、缩短格式或调整纸张尺寸。",
                                "Page \(index + 1) cannot fit the number. Reduce the font size, shorten the format or resize the page.")
        }
        return Mark(text: text, frame: frame, attributes: attributes)
    }

    /// Validate every numbered page, including later crops and longer labels.
    /// Only the first numbered page needs a preview bitmap.
    static func preview(_ source: URL, options: PDFPageNumber.Options) async throws -> UIImage {
        let document = try PDFProcessor.openForEditing(source)
        let count = document.pageCount
        guard count <= PDFBook.limit else { throw PDFProcessor.Failure.limit }
        var sample: UIImage?
        for index in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index), let ref = page.pageRef,
                      let layout = PDFRaster.png.layout(mediaBox: ref.getBoxRect(.mediaBox),
                          cropBox: ref.getBoxRect(.cropBox), sourceRotation: Int(ref.rotationAngle), rotation: 0)
                else { throw PDFProcessor.Failure.missingPage(index + 1) }
                guard try PDFTextVisibility.isUncovered(page), page.annotations.isEmpty else {
                    throw PDFProcessor.Failure.covered(index + 1)
                }
                let crop = layout.crop.size
                let size = Int(ref.rotationAngle) % 180 == 0 ? crop : CGSize(width: crop.height, height: crop.width)
                guard min(size.width, size.height) > 0, max(size.width, size.height) < 30_000 else {
                    throw DocumentIssue.invalid
                }
                guard let label = try mark(options, index: index, count: count, page: size), sample == nil else { return }
                guard let raster = PDFRaster.thumbnail.render(ref) else { throw PDFProcessor.Failure.render(index + 1) }
                let scale = 512 / max(size.width, size.height)
                let canvas = CGSize(width: ceil(size.width * scale), height: ceil(size.height * scale))
                sample = Imaging.canvas(canvas) { context in
                    context.scaleBy(x: scale, y: scale)
                    UIImage(cgImage: raster).draw(in: CGRect(origin: .zero, size: size))
                    label.draw(in: context)
                }
            }
        }
        guard let sample else { throw noBody }
        return sample
    }

    private static var noBody: DocumentIssue {
        DocumentIssue("文件只有一页，请关闭跳过封面。", "One page only. Turn off Skip cover.")
    }

    static func stamp(_ source: URL, options: PDFPageNumber.Options, to output: URL) throws {
        // PDFOverlay has a nonthrowing paint callback. Recheck the actual page
        // at write time and discard this new output if any label did not fit.
        var failure: Error?
        try PDFOverlay.write(source, to: output) { index, count, size, context in
            guard failure == nil else { return }
            do {
                guard !options.skipCover || count > 1 else { throw noBody }
                try mark(options, index: index, count: count, page: size)?.draw(in: context)
            } catch { failure = error }
        }
        if let failure {
            DocumentDisk.clean(output)
            throw failure
        }
    }
}

struct PDFPageNumberView: View {
    @StateObject private var job: PDFToolSession
    @State private var options = PDFPageNumber.Options()
    private struct Request: Equatable {
        let url: URL?
        let options: PDFPageNumber.Options
    }
    private var request: Request { Request(url: job.first?.url, options: options) }
    @State private var checked: Request?
    @State private var sample: UIImage?
    @State private var previewIssue: String?

    init(input: PDFToolFile? = nil) {
        _job = StateObject(wrappedValue: PDFToolSession(input: input))
    }

    var body: some View {
        List {
            Section {
                PDFToolInput(job: job, identifier: "pdf-number-pick")
                Picker(tr("格式", "Format"), selection: $options.format) {
                    Text("1 / N").tag(PDFPageNumber.Format.slash)
                    Text("第 1 页 / 共 N 页").tag(PDFPageNumber.Format.chineseTotal)
                    Text("第 1 页").tag(PDFPageNumber.Format.chinese)
                    Text("Page 1 of N").tag(PDFPageNumber.Format.english)
                }
                .accessibilityIdentifier("pdf-number-format")
                Picker(tr("位置", "Position"), selection: $options.corner) {
                    Text(tr("顶部左侧", "Top left")).tag(PDFPageNumber.Corner.topLeft)
                    Text(tr("顶部居中", "Top center")).tag(PDFPageNumber.Corner.topCenter)
                    Text(tr("顶部右侧", "Top right")).tag(PDFPageNumber.Corner.topRight)
                    Text(tr("底部左侧", "Bottom left")).tag(PDFPageNumber.Corner.bottomLeft)
                    Text(tr("底部居中", "Bottom center")).tag(PDFPageNumber.Corner.bottomCenter)
                    Text(tr("底部右侧", "Bottom right")).tag(PDFPageNumber.Corner.bottomRight)
                }
                .accessibilityIdentifier("pdf-number-corner")
                Toggle(tr("跳过封面", "Skip cover"), isOn: $options.skipCover)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("pdf-number-skip")
                Stepper(tr("起始页码", "Start at") + " \(options.start)", value: $options.start, in: 1...200)
                    .frame(minHeight: 44)
                Stepper(tr("字号", "Size") + " \(Int(options.fontSize))", value: $options.fontSize, in: 8...18)
                    .frame(minHeight: 44)
                Picker(tr("颜色", "Color"), selection: $options.ink) {
                    Text(tr("浅灰", "Light gray")).tag(PDFPageNumber.Ink.light)
                    Text(tr("深灰", "Dark gray")).tag(PDFPageNumber.Ink.dark)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(tr("页码写在副本上，原文件和可选文字保持不变。", "Numbers are written on a copy. The original text stays selectable."))
            }
            Section(tr("预览", "Preview")) {
                if job.first == nil {
                    Text(tr("选择 PDF 后预览首个带页码的页面。", "Choose a PDF to preview the first numbered page."))
                        .foregroundStyle(.secondary)
                } else if checked != request {
                    ProgressView()
                } else if let sample {
                    Image(uiImage: sample).resizable().scaledToFit()
                        .frame(maxWidth: .infinity).frame(height: 200)
                        .accessibilityLabel(tr("首个带页码的页面", "First numbered page"))
                        .accessibilityIdentifier("pdf-number-preview")
                        .privacySensitive()
                    let last = PDFPageNumber.lastNumber(pageCount: job.first?.pages ?? 1,
                        skipCover: options.skipCover, start: options.start)
                    Text(verbatim: PDFPageNumber.label(format: options.format, number: options.start, total: last))
                        .font(.callout.monospacedDigit()).frame(maxWidth: .infinity)
                } else if let previewIssue {
                    Text(previewIssue).foregroundStyle(Color.toolboxDanger)
                }
            }
            Section {
                Button(job.busy ? tr("正在写入…", "Writing…") : tr("导出带页码的 PDF", "Export numbered PDF")) {
                    export()
                }
                .toolboxProminent()
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(job.first == nil || job.busy || checked != request || sample == nil)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("pdf-number-export")
            }
            if let issue = job.issue {
                Text(issue).foregroundStyle(Color.toolboxDanger)
            }
        }
        .navigationTitle(tr("PDF 专业页码", "PDF page numbers"))
        .navigationBarTitleDisplayMode(.inline)
        .pdfToolSession(job)
        .task(id: request) {
            let input = request
            guard let url = input.url else { return }
            do {
                let image = try await PDFPageNumberFile.preview(url, options: input.options)
                guard !Task.isCancelled, input == request else { return }
                sample = image
                previewIssue = nil
            } catch {
                guard !Task.isCancelled, input == request else { return }
                sample = nil
                previewIssue = error.localizedDescription
            }
            checked = input
        }
    }

    private func export() {
        guard let source = job.first else { return }
        let chosen = options
        job.run({
            try PDFToolFile.write("PDF页码.pdf", pages: source.pages) { output in
                try PDFPageNumberFile.stamp(source.url, options: chosen, to: output)
            }
        }) { job.share = $0 }
    }
}
