import PDFKit
import QuickLook
import SwiftUI

struct ResultPDFView: View {
    let url: URL
    @State private var pdf: PDFDocument?
    var body: some View {
        Group {
            if let pdf { DocumentView(pdf: pdf) } else { ProgressView() }
        }.task(id: url) { pdf = await Task.detached { PDFDocument(url: url) }.value }
    }
    struct DocumentView: UIViewRepresentable {
        let pdf: PDFDocument
        func makeUIView(context: Context) -> PDFView {
            let view = PDFView()
            view.document = pdf
            view.autoScales = true
            view.backgroundColor = .secondarySystemBackground
            return view
        }
        func updateUIView(_ view: PDFView, context: Context) {}
    }
}
struct Thumbnail: View {
    let url: URL
    var page = 0
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: url.isPDF ? "doc.richtext" : "doc").foregroundStyle(.tint)
            }
        }.frame(width: 42, height: 54).clipShape(.rect(cornerRadius: 6))
            .accessibilityHidden(true)
            .task(id: url) {
                let file = url
                let number = page
                image = await Task.detached(priority: .utility) {
                    if file.isPDF, let pdf = CGPDFDocument(file as CFURL), let ref = pdf.page(at: number + 1),
                        let cg = PDFRaster.thumbnail.render(ref)
                    {
                        return UIImage(cgImage: cg)
                    }
                    return file.isPhoto ? try? Imaging.decode(file, edge: 170) : nil
                }.value
            }
    }
}
struct ResultPreview: View {
    var product: DocumentProduct
    var saved: DocumentRecord?
    var commit: ((String?) async throws -> DocumentRecord)?
    @State var name: String
    @State private var original = false
    @State private var quick: URL?
    @State private var published: DocumentRecord?
    @State private var saving = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    var sizeSummary: String {
        let result = sizeText(product.after)
        let sizes = sizeText(product.before) + " → " + result + "  ·  "
        switch DocumentSizeChange(before: product.before, after: product.after) {
        case .unchanged:
            return product.target == 0 ? result : result + tr("  ·  大小未变", "  ·  Unchanged")
        case .reduced(let amount): return sizes + tr("节省 ", "Saved ") + amount
        case .increased(let amount): return sizes + tr("增加 ", "Added ") + amount
        }
    }
    var files: [URL] { (published ?? saved)?.files ?? product.files }
    var body: some View {
        VStack(spacing: 10) {
            if let quality = product.quality {
                WordQualityCard(report: quality)
            } else if let notice = product.notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            if let baseline = product.baseline, baseline.isPDF, product.files.first?.pathExtension.lowercased() == "docx" {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(tr("原 PDF 对照", "Original PDF")).font(.subheadline.weight(.semibold))
                        Spacer()
                        if let result = files.first {
                            Button(tr("预览 Word", "Preview Word")) { quick = result }
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("word-open-export")
                        }
                    }
                    ResultPDFView(url: baseline).frame(minHeight: 110, maxHeight: 220)
                }
                .padding(.horizontal)
                .accessibilityIdentifier("word-original-preview")
            }
            if product.missed && product.before == 0 { Text("前序压缩未达到目标").foregroundStyle(.orange) }
            if product.before > 0 {
                VStack(spacing: 4) {
                    Text(sizeSummary)
                        .accessibilityIdentifier("result-size")
                        .font(.headline).monospacedDigit()
                    if product.target > 0 {
                        Text(
                            "目标 ≤ \(product.target) 字节"
                                + (product.files.count == 1 ? " · 实际 \(product.after) 字节" : " · \(product.misses) 个未达标")
                        )
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if product.missed {
                        Label(
                            tr("未达目标，已保留较清晰版本", "Target not met. Kept a clearer copy."),
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.footnote).foregroundStyle(.orange)
                    }
                    if let baseline = product.baseline, baseline != product.files.first {
                        GlassTabs(
                            "对比", selection: $original, options: [true, false],
                            title: { $0 ? tr("原版", "Original") : tr("结果", "Result") })
                    }
                }.padding(.horizontal)
            }
            if files.count == 1, let file = files.first, file.isPDF {
                let url = original ? (product.baseline ?? file) : file
                ResultPDFView(url: url).id(url)
            } else {
                List(files, id: \.self) { file in
                    Button {
                        quick = file
                    } label: {
                        HStack {
                            Thumbnail(url: file)
                            Text(file.lastPathComponent).foregroundStyle(.primary)
                        }
                    }
                }.listStyle(.plain)
            }
            if let commit, published == nil {
                VStack {
                    HStack {
                        TextField(tr("保留原名", "Keep names"), text: $name).textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("outputName")
                        if files.count == 1 {
                            Text("." + (files.first?.pathExtension ?? "")).foregroundStyle(.secondary)
                        }
                    }
                    if files.count > 1 && !name.isEmpty {
                        Text(tr("按顺序编号", "Numbered in order") + " · \(name)-001…").font(.caption)
                    }
                    Button {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                published = try await commit(name.isEmpty ? nil : name)
                                original = false
                            } catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        Label(tr("保存副本", "Save copy"), systemImage: "folder.badge.plus").frame(maxWidth: .infinity)
                    }.toolboxProminent().controlSize(.large).disabled(saving || original)
                        .accessibilityIdentifier("save")
                }.padding(.horizontal)
            } else {
                ShareLink(items: files) {
                    Label(tr("分享或存储到文件", "Share or Save to Files"), systemImage: "square.and.arrow.up").frame(
                        maxWidth: .infinity)
                }.toolboxProminent().controlSize(.large).padding(.horizontal).disabled(original)
                    .accessibilityIdentifier("share")
            }
        }.padding(.bottom, 8).navigationTitle(
            published != nil ? tr("已保存", "Saved") : saved?.names.first ?? tr("预览", "Preview")
        )
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(saving)
        .quickLookPreview($quick)
        .problem($error)
    }
}
/// Conversion counts stay on the result sheet so the user can compare them
/// with the original PDF before saving the Word copy.
private struct WordQualityCard: View {
    let report: WordQualityReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("文档结构", "Document structure")).font(.subheadline.weight(.semibold))
            qualityRow(tr("页数", "Pages"), "\(report.pages)")
            qualityRow(tr("图像块", "Image regions"), "\(report.nativeImages)")
            qualityRow(tr("矢量图形", "Vector shapes"), "\(report.vectorShapes)")
            qualityRow(tr("可编辑段落", "Editable paragraphs"), "\(report.editableParagraphs)")
            qualityRow(tr("表格", "Tables"), "\(report.tables)")
            if report.scannedPages > 0 {
                Label(tr("有 \(report.scannedPages) 页没有可提取文字，需要整页识字。",
                         "\(report.scannedPages) pages have no extractable text. Use OCR to edit them."),
                      systemImage: "text.viewfinder")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            ForEach(report.overflowWarnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("word-quality")
    }

    private func qualityRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
        .frame(minHeight: 28)
    }
}

extension View {
    func problem(_ message: Binding<String?>) -> some View {
        alert(
            tr("无法完成", "Couldn’t finish"),
            isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
        ) {
            Button(tr("好", "OK"), role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
