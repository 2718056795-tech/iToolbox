import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Draw a vector status stamp onto a copy. The source file stays unchanged.
enum PDFStampFile {
    static func stamp(_ source: URL, options: PDFStamp.Options, to output: URL) throws {
        guard options.text.trimmingCharacters(in: .whitespacesAndNewlines).count <= 16 else {
            throw DocumentIssue("印章文案不能超过 16 个字符。", "Limit stamp text to 16 characters.")
        }
        let title = PDFStamp.cleaned(options.text)
        let date = PDFStamp.dateLine(includeDate: options.includeDate, date: options.date)
        try PDFOverlay.write(source, to: output) { index, count, size, context in
            guard PDFStamp.applies(pageIndex: index, pageCount: count, scope: options.scope) else { return }
            draw(title: title, date: date, page: size, options: options, context: context)
        }
    }

    private static func draw(
        title: String, date: String?, page: CGSize, options: PDFStamp.Options, context c: CGContext
    ) {
        // NSString.draw paints into the current UIKit context. The PDF renderer
        // owns `c`, but that context is not always the current one.
        UIGraphicsPushContext(c)
        defer { UIGraphicsPopContext() }
        let frame = PDFStamp.frame(page: page, corner: options.corner, title: title, dated: date != nil, angle: options.angle)
        let rgb = PDFStamp.rgb(options.ink)
        let ink = UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.92)
        c.saveGState()
        c.translateBy(x: frame.midX, y: frame.midY)
        c.rotate(by: PDFStamp.angle(options.angle) * .pi / 180)
        let factor = frame.height / (date == nil ? 42 : 56)
        c.scaleBy(x: factor, y: factor)
        let size = CGSize(width: frame.width / factor, height: frame.height / factor)
        let local = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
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
    @StateObject private var job = PDFToolSession()
    @State private var preset = PDFStamp.Preset.reviewed
    @State private var custom = ""
    @State private var options = PDFStamp.Options()

    private var stampText: String {
        let typed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? preset.rawValue : typed
    }

    var body: some View {
        List {
            Section {
                Button { job.pick() } label: {
                    HStack {
                        Text("PDF")
                        Spacer()
                        Text(job.first?.name ?? tr("选择 PDF", "Choose PDF"))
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
                Button(job.busy ? tr("正在写入…", "Writing…") : tr("导出带印章的 PDF", "Export stamped PDF")) {
                    export()
                }
                .toolboxProminent()
                .disabled(job.first == nil || job.busy)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("pdf-stamp-export")
            }
            if let issue = job.issue {
                Text(issue).foregroundStyle(.red)
            }
        }
        .navigationTitle(tr("PDF 矢量印章", "PDF stamp"))
        .navigationBarTitleDisplayMode(.inline)
        .pdfToolSession(job)
    }

    private func export() {
        guard let source = job.first else { return }
        var chosen = options
        chosen.text = stampText
        if chosen.includeDate {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            chosen.date = formatter.string(from: Date())
        }
        job.run({
            try PDFToolFile.write("PDF印章.pdf", pages: source.pages) { output in
                try PDFStampFile.stamp(source.url, options: chosen, to: output)
            }
        }) { job.share = $0 }
    }
}

private struct PDFStampPreview: View {
    var title: String
    var options: PDFStamp.Options

    var body: some View {
        let page = CGSize(width: 220, height: 148)
        let dated = options.includeDate
        let box = PDFStamp.frame(page: page, corner: options.corner, title: title, dated: dated, angle: options.angle)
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
                    Text(PDFStamp.cleaned(title)).lineLimit(1).minimumScaleFactor(0.3)
                        .font(.system(size: 13, weight: .semibold))
                    if dated {
                        Text(Date.now, format: .dateTime.year().month(.twoDigits).day(.twoDigits))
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
