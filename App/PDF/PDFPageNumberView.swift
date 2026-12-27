import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Stamp page numbers onto a copy. The source file is left unchanged.
enum PDFPageNumberFile {
    static func stamp(_ source: URL, options: PDFPageNumber.Options, to output: URL) throws {
        guard let document = PDFDocument(url: source), document.pageCount > 0 else {
            throw DocumentIssue.invalid
        }
        let pageCount = document.pageCount
        let total = PDFPageNumber.numberedCount(pageCount: pageCount, skipCover: options.skipCover)
        let size = PDFPageNumber.fontSize(options.fontSize)
        let gray = PDFPageNumber.gray(options.ink)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: output) { context in
            for index in 0..<pageCount {
                guard let page = document.page(at: index), let ref = page.pageRef else { continue }
                let box = page.bounds(for: .cropBox)
                let rect = CGRect(origin: .zero, size: box.size)
                context.beginPage(withBounds: rect, pageInfo: [:])
                let c = context.cgContext
                c.saveGState()
                c.translateBy(x: 0, y: box.height)
                c.scaleBy(x: 1, y: -1)
                c.concatenate(ref.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
                c.drawPDFPage(ref)
                c.restoreGState()
                guard let number = PDFPageNumber.displayNumber(
                    pageIndex: index, pageCount: pageCount, skipCover: options.skipCover, start: options.start
                ) else { continue }
                let text = PDFPageNumber.label(format: options.format, number: number, total: max(1, total))
                draw(text, page: box.size, options: options, fontSize: size, gray: gray, context: c)
            }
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
    @State private var source: URL?
    @State private var picking = false
    @State private var options = PDFPageNumber.Options()
    @State private var issue: String?
    @State private var busy = false
    @State private var share: URL?
    @State private var pageCount = 0

    var body: some View {
        List {
            Section {
                Button { picking = true } label: {
                    HStack {
                        Text("PDF")
                        Spacer()
                        Text(source?.lastPathComponent ?? tr("选择 PDF", "Choose PDF"))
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
                PDFPageNumberPreview(options: options, pageCount: max(pageCount, 3))
                    .frame(height: 168)
                    .accessibilityIdentifier("pdf-number-preview")
            }
            Section {
                Button(busy ? tr("正在写入…", "Writing…") : tr("导出带页码的 PDF", "Export numbered PDF")) {
                    export()
                }
                .toolboxProminent()
                .disabled(source == nil || busy)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("pdf-number-export")
            }
            if let issue {
                Text(issue).foregroundStyle(.red)
            }
        }
        .navigationTitle(tr("PDF 专业页码", "PDF page numbers"))
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url):
                source = url
                issue = nil
                share = nil
                pageCount = PDFDocument(url: url)?.pageCount ?? 0
            case .failure:
                issue = tr("没有选到 PDF。", "No PDF was selected.")
            }
        }
        .sheet(isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } })) {
            if let share { MediaShare(files: [share]) }
        }
    }

    private func export() {
        guard let source else { return }
        busy = true
        issue = nil
        let chosen = options
        Task.detached(priority: .userInitiated) {
            let accessed = source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            do {
                let output = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PDF页码.pdf")
                try PDFPageNumberFile.stamp(source, options: chosen, to: output)
                await MainActor.run {
                    share = output
                    busy = false
                }
            } catch {
                await MainActor.run {
                    issue = tr("无法写入页码。", "Could not write page numbers.")
                    busy = false
                }
            }
        }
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
        let total = max(1, PDFPageNumber.numberedCount(pageCount: pageCount, skipCover: options.skipCover))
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
