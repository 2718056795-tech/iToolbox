import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Stamp page numbers onto a copy. The source file is left unchanged.
enum PDFPageNumberFile {
    static func stamp(_ source: URL, options: PDFPageNumber.Options, to output: URL) throws {
        try PDFOverlay.write(source, to: output) { index, count, size, context in
            guard let number = PDFPageNumber.displayNumber(pageIndex: index, pageCount: count,
                    skipCover: options.skipCover, start: options.start) else { return }
            let last = PDFPageNumber.lastNumber(pageCount: count, skipCover: options.skipCover, start: options.start)
            let text = PDFPageNumber.label(format: options.format, number: number, total: last)
            draw(text, page: size, options: options, fontSize: PDFPageNumber.fontSize(options.fontSize),
                 gray: PDFPageNumber.gray(options.ink), context: context)
        }
    }

    private static func draw(
        _ text: String, page: CGSize, options: PDFPageNumber.Options,
        fontSize: CGFloat, gray: CGFloat, context c: CGContext
    ) {
        // NSString.draw paints into the current UIKit context. The PDF renderer
        // owns `c`, but that context is not always the current one.
        UIGraphicsPushContext(c)
        defer { UIGraphicsPopContext() }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: UIColor(white: gray, alpha: 1),
        ]
        let measured = (text as NSString).size(withAttributes: attrs)
        let origin = PDFPageNumber.origin(corner: options.corner, page: page, text: measured, fontSize: fontSize)
        (text as NSString).draw(at: origin, withAttributes: attrs)
    }
}

struct PDFPageNumberView: View {
    @StateObject private var job = PDFToolSession()
    @State private var options = PDFPageNumber.Options()

    var body: some View {
        List {
            Section {
                Button { job.pick() } label: {
                    HStack {
                        Text("PDF")
                        Spacer()
                        Text(job.first?.url.lastPathComponent ?? tr("选择 PDF", "Choose PDF"))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("pdf-number-pick")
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
                if options.skipCover && job.first?.pages == 1 {
                    Text(tr("文件只有一页，请关闭跳过封面。", "One page only. Turn off Skip cover."))
                } else {
                    PDFPageNumberPreview(options: options, pageCount: job.first?.pages ?? 3)
                        .frame(height: 168)
                        .accessibilityIdentifier("pdf-number-preview")
                }
            }
            Section {
                Button(job.busy ? tr("正在写入…", "Writing…") : tr("导出带页码的 PDF", "Export numbered PDF")) {
                    export()
                }
                .toolboxProminent()
                .disabled(job.first == nil || job.busy || (options.skipCover && job.first?.pages == 1))
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("pdf-number-export")
            }
            if let issue = job.issue {
                Text(issue).foregroundStyle(.red)
            }
        }
        .navigationTitle(tr("PDF 专业页码", "PDF page numbers"))
        .navigationBarTitleDisplayMode(.inline)
        .pdfToolSession(job)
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

private struct PDFPageNumberPreview: View {
    var options: PDFPageNumber.Options
    var pageCount: Int

    var body: some View {
        let page = CGSize(width: 220, height: 148)
        let number = PDFPageNumber.displayNumber(
            pageIndex: options.skipCover ? 1 : 0, pageCount: pageCount,
            skipCover: options.skipCover, start: options.start
        ) ?? options.start
        let total = PDFPageNumber.lastNumber(pageCount: pageCount, skipCover: options.skipCover, start: options.start)
        let label = PDFPageNumber.label(format: options.format, number: number, total: total)
        let font = PDFPageNumber.fontSize(options.fontSize) * 0.7
        let text = CGSize(width: CGFloat(label.count) * font * 0.62, height: font * 1.2)
        let origin = PDFPageNumber.origin(corner: options.corner, page: page, text: text, fontSize: font)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.secondarySystemBackground))
            Text(options.skipCover ? tr("封面不编号", "Cover stays blank") : tr("示例正文", "Sample page"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(12)
            Text(label)
                .font(.system(size: font, weight: .medium))
                .foregroundStyle(Color(white: PDFPageNumber.gray(options.ink)))
                .offset(x: origin.x, y: origin.y)
        }
        .frame(width: page.width, height: page.height)
        .frame(maxWidth: .infinity)
    }
}
