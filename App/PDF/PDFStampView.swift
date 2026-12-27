import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Draw a vector status stamp onto a copy. The source file stays unchanged.
enum PDFStampFile {
    static func stamp(_ source: URL, options: PDFStamp.Options, to output: URL) throws {
        guard let document = PDFDocument(url: source), document.pageCount > 0 else {
            throw DocumentIssue.invalid
        }
        let pageCount = document.pageCount
        let title = PDFStamp.cleaned(options.text)
        let date = PDFStamp.dateLine(includeDate: options.includeDate, date: options.date)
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
                guard PDFStamp.applies(pageIndex: index, pageCount: pageCount, scope: options.scope) else { continue }
                draw(title: title, date: date, page: box.size, options: options, context: c)
            }
        }
    }

    private static func draw(
        title: String, date: String?, page: CGSize, options: PDFStamp.Options, context c: CGContext
    ) {
        // NSString.draw paints into the current UIKit context. The PDF renderer
        // owns `c`, but that context is not always the current one.
        UIGraphicsPushContext(c)
        defer { UIGraphicsPopContext() }
        let frame = PDFStamp.frame(page: page, corner: options.corner, title: title, dated: date != nil)
        let rgb = PDFStamp.rgb(options.ink)
        let ink = UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.92)
        c.saveGState()
        c.translateBy(x: frame.midX, y: frame.midY)
        c.rotate(by: PDFStamp.angle(options.angle) * .pi / 180)
        let local = CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height)
        let outer = UIBezierPath(roundedRect: local, cornerRadius: 4)
        let inner = UIBezierPath(roundedRect: local.insetBy(dx: 3.5, dy: 3.5), cornerRadius: 2)
        ink.setStroke()
        outer.lineWidth = 2.2
        inner.lineWidth = 1
        outer.stroke()
        inner.stroke()
        let titleFont = UIFont.systemFont(ofSize: title.count > 4 ? 15 : 18, weight: .semibold)
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: ink]
        let titleSize = (title as NSString).size(withAttributes: titleAttrs)
        let titleY = date == nil ? -titleSize.height / 2 : -titleSize.height / 2 - 7
        (title as NSString).draw(at: CGPoint(x: -titleSize.width / 2, y: titleY), withAttributes: titleAttrs)
        if let date {
            let dateAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 9, weight: .medium),
                .foregroundColor: ink,
            ]
            let dateSize = (date as NSString).size(withAttributes: dateAttrs)
            (date as NSString).draw(at: CGPoint(x: -dateSize.width / 2, y: 6), withAttributes: dateAttrs)
        }
        c.restoreGState()
    }
}

struct PDFStampView: View {
    @State private var source: URL?
    @State private var picking = false
    @State private var preset = PDFStamp.Preset.reviewed
    @State private var custom = ""
    @State private var options = PDFStamp.Options()
    @State private var issue: String?
    @State private var busy = false
    @State private var share: URL?

    private var stampText: String {
        let typed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? preset.rawValue : typed
    }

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
                .accessibilityIdentifier("pdf-stamp-pick")
                Picker(tr("印章", "Stamp"), selection: $preset) {
                    ForEach(PDFStamp.Preset.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .accessibilityIdentifier("pdf-stamp-preset")
                TextField(tr("自定义文案", "Custom text"), text: $custom)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("pdf-stamp-custom")
                Toggle(tr("附加日期", "Add date"), isOn: $options.includeDate)
                    .frame(minHeight: 44)
                Picker(tr("颜色", "Color"), selection: $options.ink) {
                    Text(tr("印泥红", "Seal red")).tag(PDFStamp.Ink.red)
                    Text(tr("商务蓝", "Business blue")).tag(PDFStamp.Ink.blue)
                    Text(tr("炭黑", "Charcoal")).tag(PDFStamp.Ink.black)
                }
                .pickerStyle(.segmented)
                Picker(tr("位置", "Position"), selection: $options.corner) {
                    Text(tr("右上", "Top right")).tag(PDFStamp.Corner.topRight)
                    Text(tr("右下", "Bottom right")).tag(PDFStamp.Corner.bottomRight)
                    Text(tr("居中", "Center")).tag(PDFStamp.Corner.center)
                    Text(tr("左上", "Top left")).tag(PDFStamp.Corner.topLeft)
                    Text(tr("左下", "Bottom left")).tag(PDFStamp.Corner.bottomLeft)
                }
                Picker(tr("角度", "Angle"), selection: $options.angle) {
                    Text("-15°").tag(-15.0)
                    Text("0°").tag(0.0)
                    Text("+15°").tag(15.0)
                }
                .pickerStyle(.segmented)
                Picker(tr("范围", "Pages"), selection: $options.scope) {
                    Text(tr("全部页", "All pages")).tag(PDFStamp.Scope.all)
                    Text(tr("仅首页", "First page")).tag(PDFStamp.Scope.first)
                    Text(tr("仅末页", "Last page")).tag(PDFStamp.Scope.last)
                }
            } footer: {
                Text(tr("印章画在副本上，原文件和可选文字保持不变。", "The stamp is drawn on a copy. The original text stays selectable."))
            }
            Section(tr("预览", "Preview")) {
                PDFStampPreview(title: stampText, options: options)
                    .frame(height: 168)
                    .accessibilityIdentifier("pdf-stamp-preview")
            }
            Section {
                Button(busy ? tr("正在写入…", "Writing…") : tr("导出带印章的 PDF", "Export stamped PDF")) {
                    export()
                }
                .toolboxProminent()
                .disabled(source == nil || busy)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("pdf-stamp-export")
            }
            if let issue {
                Text(issue).foregroundStyle(.red)
            }
        }
        .navigationTitle(tr("PDF 矢量印章", "PDF stamp"))
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url):
                source = url
                issue = nil
                share = nil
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
        var chosen = options
        chosen.text = stampText
        if chosen.includeDate {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            chosen.date = formatter.string(from: Date())
        }
        Task.detached(priority: .userInitiated) {
            let accessed = source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            do {
                let output = FileManager.default.temporaryDirectory.appendingPathComponent("PDF印章.pdf")
                try PDFStampFile.stamp(source, options: chosen, to: output)
                await MainActor.run {
                    share = output
                    busy = false
                }
            } catch {
                await MainActor.run {
                    issue = tr("无法写入印章。", "Could not write the stamp.")
                    busy = false
                }
            }
        }
    }
}

private struct PDFStampPreview: View {
    var title: String
    var options: PDFStamp.Options

    var body: some View {
        let page = CGSize(width: 220, height: 148)
        let dated = options.includeDate
        let box = PDFStamp.frame(page: page, corner: options.corner, title: title, dated: dated)
        let rgb = PDFStamp.rgb(options.ink)
        let ink = Color(red: rgb.0, green: rgb.1, blue: rgb.2)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.secondarySystemBackground))
            Text(tr("示例正文", "Sample page"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(12)
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(ink, lineWidth: 2)
                RoundedRectangle(cornerRadius: 2)
                    .stroke(ink, lineWidth: 1)
                    .padding(3.5)
                VStack(spacing: 2) {
                    Text(PDFStamp.cleaned(title))
                        .font(.system(size: 13, weight: .semibold))
                    if dated {
                        Text("2026-12-27")
                            .font(.system(size: 8, weight: .medium))
                    }
                }
                .foregroundStyle(ink)
            }
            .frame(width: box.width, height: box.height)
            .rotationEffect(.degrees(Double(PDFStamp.angle(options.angle))))
            .offset(x: box.minX, y: box.minY)
        }
        .frame(width: page.width, height: page.height)
        .frame(maxWidth: .infinity)
    }
}
