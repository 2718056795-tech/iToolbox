import PDFKit
import QuickLook
import SwiftUI
import UIKit

struct ResultPDFView: View {
    let url: URL
    @State private var pdf: PDFDocument?
    @State private var failed = false
    var body: some View {
        Group {
            if let pdf {
                DocumentView(pdf: pdf)
            } else if failed {
                ContentUnavailableView(tr("无法预览此 PDF", "Cannot preview PDF"), systemImage: "doc",
                    description: Text(tr("文件可能已移动、锁定或损坏。", "The file may be missing, locked or damaged.")))
            } else { ProgressView() }
        }
        .task(id: url) {
            let file = url
            failed = false
            pdf = nil
            let value = await Task.detached(priority: .userInitiated) { () -> PDFDocument? in
                guard let document = PDFDocument(url: file), !document.isLocked, document.pageCount > 0 else { return nil }
                return document
            }.value
            guard !Task.isCancelled else { return }
            pdf = value
            failed = value == nil
        }
    }
    struct DocumentView: UIViewRepresentable {
        let pdf: PDFDocument
        func makeUIView(context: Context) -> PDFView {
            let view = PDFView()
            view.document = pdf
            view.autoScales = true
            view.backgroundColor = .secondarySystemBackground
            Self.keepSiblingControlsTappable(view)
            return view
        }
        func updateUIView(_ view: PDFView, context: Context) {
            if view.document !== pdf { view.document = pdf }
            Self.keepSiblingControlsTappable(view)
            // PDFKit installs its scroll and zoom recognizers after the
            // document is attached. Those recognizers otherwise cancel the
            // touch that should switch the compare control above the preview.
            DispatchQueue.main.async { Self.keepSiblingControlsTappable(view) }
        }

        private static func keepSiblingControlsTappable(_ view: UIView) {
            for gesture in view.gestureRecognizers ?? [] {
                gesture.cancelsTouchesInView = false
                gesture.delaysTouchesEnded = false
            }
            for child in view.subviews { keepSiblingControlsTappable(child) }
        }
    }
}
struct Thumbnail: View {
    let url: URL
    var page = 0
    @State private var image: (id: ThumbnailID, value: UIImage)?
    @State private var protectedPage: ThumbnailID?
    var body: some View {
        let id = ThumbnailID(url: url, page: page)
        let covered = protectedPage == id
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            if covered {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                    .accessibilityLabel(tr("含批注或表单，已隐藏预览", "Preview hidden for annotations or forms"))
            } else if let image, image.id == id {
                Image(uiImage: image.value).resizable().scaledToFit().privacySensitive()
            } else {
                Image(systemName: url.isPDF ? "doc.richtext" : "doc").foregroundStyle(.tint)
            }
        }.frame(width: 42, height: 54).clipShape(.rect(cornerRadius: 6))
            .accessibilityHidden(!covered)
            .task(id: id) {
                image = nil
                protectedPage = nil
                let file = id.url
                if file.isPDF {
                    let leaf = PDFLeaf(file: file, name: file.lastPathComponent, index: id.page)
                    do {
                        let bitmap = try await PDFPageRenderer.thumbnails.render(leaf)
                        guard !Task.isCancelled else { return }
                        image = (id, UIImage(cgImage: bitmap))
                    } catch PDFProcessor.Failure.covered {
                        guard !Task.isCancelled else { return }
                        protectedPage = id
                    } catch {
                        // Leave the document icon in place for unreadable files.
                        return
                    }
                } else if file.isPhoto {
                    let value = await Task.detached(priority: .utility) {
                        try? Imaging.decode(file, edge: 170)
                    }.value
                    if let value, !Task.isCancelled { image = (id, value) }
                }
            }
    }
    private struct ThumbnailID: Equatable { let url: URL; let page: Int }
}
/// The repository appends the extension and numbers batches. Accept a pasted
/// filename as well as a stem without duplicating a matching extension.
enum DocumentOutputName {
    static func stem(_ base: String, count: Int, number: Int) -> String {
        count > 1 ? base + String(format: "-%03d", number) : base
    }

    static func base(_ text: String, files: [URL], start: Int = 1) throws -> String? {
        try plan(text, files: files, start: start).base
    }

    /// Show the first complete filename without creating a file. The same
    /// ordinal is used when publishing to the library and when sharing a page.
    static func plan(_ text: String, files: [URL], start: Int = 1) throws -> (base: String?, first: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, files.first?.lastPathComponent) }
        var name = trimmed
        if let ext = files.first?.pathExtension, !ext.isEmpty,
           trimmed.lowercased().hasSuffix("." + ext.lowercased()),
           files.allSatisfy({ $0.pathExtension.caseInsensitiveCompare(ext) == .orderedSame }) {
            name = String(trimmed.dropLast(ext.count + 1))
        }
        let base = try DocumentDisk.safe(name)
        guard (1...999_999).contains(start) else { throw DocumentIssue.invalid }
        // Test the final component, including the extension and each actual
        // ordinal. A mixed-format batch can have its longest extension first.
        var first: String?
        for (offset, file) in files.enumerated() {
            let numbered = stem(base, count: files.count, number: start + offset)
            let ext = file.pathExtension
            let filename = try DocumentDisk.safe(numbered + (ext.isEmpty ? "" : "." + ext))
            if offset == 0 { first = filename }
        }
        return (base, first)
    }
}

struct DocumentNameField: View {
    @Binding var name: String
    let files: [URL]
    var sequenceStart = 1
    var identifier = "outputName"
    var surface: Color = .toolboxWell
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let preview = try? DocumentOutputName.plan(name, files: files, start: sequenceStart)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField(tr("保留原名", "Keep names"), text: $name)
                    .textFieldStyle(.plain).autocorrectionDisabled()
                    .textInputAutocapitalization(.never).submitLabel(.done)
                    .accessibilityLabel(files.count > 1 ? tr("文件名前缀", "Filename prefix") : tr("文件名", "Filename"))
                    .accessibilityIdentifier(identifier)
                if files.count == 1, let ext = files.first?.pathExtension, !ext.isEmpty,
                   !name.lowercased().hasSuffix("." + ext.lowercased()) {
                    Text("." + ext).foregroundStyle(Color.toolboxDetail)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(surface, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5).allowsHitTesting(false) }
            // Keep the row height steady as the first character arrives.
            // The unedited batch already has real output names to preview.
            if files.count > 1, let first = preview?.first {
                Text(verbatim: tr("首个文件", "First file") + " · " + first)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1).truncationMode(.middle)
                    .privacySensitive()
                    .accessibilityIdentifier("output-sequence")
            } else if preview == nil {
                Label(tr("请缩短文件名或移除无效字符。", "Shorten the name or remove invalid characters."),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("output-name-error")
            }
        }
    }
}

struct ResultPreview: View {
    var product: DocumentProduct
    var saved: DocumentRecord?
    var commit: (@MainActor (String?) async throws -> DocumentRecord)?
    @State var name: String
    var sequenceStart = 1
    @Binding var saving: Bool
    @State private var original = false
    @State private var inspectingQuality = false
    @State private var exportingTree = false
    @State private var treeSaved = false
    @State private var quick: URL?
    @State private var wordSheet: WordSheet?
    @State private var published: DocumentRecord?
    @State private var shareTask: Task<Void, Never>?
    @State private var pdfShare: PDFResultShare?
    @State private var nextLaunch: DocumentLaunch?
    @Environment(\.dynamicTypeSize) private var typeSize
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
    private var targetSummary: String {
        if product.files.count > 1 {
            let limit = tr("每份 ≤ \(product.target) 字节", "Per file ≤ \(product.target) bytes")
            let status = product.misses == 0
                ? tr("全部达标", "All within target")
                : tr("\(product.misses) 个未达标", "\(product.misses) over target")
            return limit + " · " + status
        }
        let limit = tr("目标 ≤ \(product.target) 字节", "Target ≤ \(product.target) bytes")
        let actual = tr("实际 \(product.after) 字节", "Actual \(product.after) bytes")
        return limit + " · " + actual
    }
    private var targetWarning: String {
        if product.compressionFiles.isEmpty {
            return tr("未达目标，已保留高画质排版。可调大目标或减少页数。",
                      "Over target. Kept the high-quality layout. Increase the limit or use fewer pages.")
        }
        return tr("超限文件已保留原版或常规优化版。可调大目标或拆分 PDF。",
                  "Files over target kept the original or standard optimization. Increase the limit or split the PDF.")
    }

    @ViewBuilder private func fileLabel(_ file: URL, index: Int) -> some View {
        let name = displayPath(file)
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: name).lineLimit(3).truncationMode(.middle).foregroundStyle(.primary)
            if product.compressionFiles.indices.contains(index) {
                let item = product.compressionFiles[index]
                if item.sourceName != name {
                    Text(verbatim: tr("原件 ", "Source ") + item.sourceName)
                        .font(.caption).lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary)
                }
                let bytes = tr("\(item.bytes) 字节", "\(item.bytes) bytes")
                if product.target > 0 {
                    let over = item.exceeds(product.target)
                    let status = over ? tr("未达标", "Over target") : tr("已达标", "Within target")
                    Label(bytes + " · " + status, systemImage: over ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.caption).monospacedDigit().foregroundStyle(over ? Color.toolboxWarning : Color.secondary)
                        .accessibilityIdentifier("result-file-size-\(index)")
                } else {
                    Text(bytes).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }

    private func displayPath(_ url: URL) -> String {
        guard let folder = product.archiveFolder, published == nil, saved == nil else { return url.lastPathComponent }
        return url.pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
    }

    private func sharePDF(_ result: ComposerPDFResult) {
        guard !saving, !original, shareTask == nil, pdfShare == nil, nextLaunch == nil else { return }
        shareTask = Task { @MainActor in
            defer { shareTask = nil }
            do {
                let item = try await result.prepareShare()
                guard !Task.isCancelled, !original else { return }
                pdfShare = item
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private var pdfActions: some View {
        if commit != nil, saved == nil,
           let result = ComposerPDFResult(product, published: published, name: name, start: sequenceStart) {
            let actions = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
            actions {
                if published == nil {
                    Button { sharePDF(result) } label: {
                        if shareTask != nil {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 44)
                        } else {
                            Label(tr("直接分享", "Share"), systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    .accessibilityIdentifier("result-share")
                }
                Menu {
                    ForEach(ComposerPDFResult.nextTools) { tool in
                        Button(tool.name, systemImage: tool.symbol) {
                            guard !saving, !original, shareTask == nil, pdfShare == nil, nextLaunch == nil else { return }
                            do { nextLaunch = try result.launch(tool) }
                            catch { self.error = error.localizedDescription }
                        }
                        .accessibilityIdentifier("result-" + tool.rawValue)
                    }
                } label: {
                    Label(tr("继续处理", "Continue"), systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("result-continue")
            }
            .padding(.horizontal)
            .disabled(original)
            .onDisappear { shareTask?.cancel() }
            .sheet(item: $pdfShare) { PDFResultShareSheet(item: $0) }
            .sheet(item: $nextLaunch) { launch in
                // Break the recursive Composer → ResultPreview → Composer view type.
                AnyView(Composer(launch: launch))
            }
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            if let quality = product.quality {
                let clean = quality.overflowWarnings.isEmpty && quality.scannedPages == 0
                Button { inspectingQuality = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: clean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(clean ? Color.toolboxSuccess : Color.toolboxWarning)
                            .accessibilityHidden(true)
                        Text(tr("\(quality.pages) 页 · \(quality.editableParagraphs) 段可编辑文字",
                                "\(quality.pages) pages · \(quality.editableParagraphs) editable paragraphs"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                        Spacer()
                        Text(tr("结构", "Details"))
                            .font(.subheadline)
                            .foregroundStyle(Color.toolboxDetail)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .panelSurface(radius: 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PanelButtonStyle())
                .padding(.horizontal)
                .padding(.top, 4)
                .accessibilityIdentifier("word-quality")
                .sheet(isPresented: $inspectingQuality) {
                    NavigationStack {
                        ScrollView {
                            VStack(spacing: 12) {
                                WordQualityCard(report: quality)
                                if let notice = product.notice {
                                    Text(verbatim: notice).font(.footnote).foregroundStyle(Color.toolboxDetail)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                                }
                            }
                            .padding(.top, 12).padding(.bottom, 20)
                        }
                        .background(ToolboxBackdrop())
                        .navigationTitle(tr("文档结构", "Document structure")).navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button(tr("完成", "Done")) { inspectingQuality = false } }
                    }
                    .tint(Color.toolboxTint)
                    .presentationDetents([.medium, .large])
                }
            } else if let notice = product.notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            if product.earlierMiss {
                Text(tr("前序压缩未达到当时的目标。", "An earlier compression step missed its own target."))
                    .font(.footnote).foregroundStyle(Color.toolboxWarning)
                    .accessibilityIdentifier("result-earlier-miss")
            }
            if product.before > 0 {
                VStack(spacing: 4) {
                    Text(sizeSummary)
                        .accessibilityIdentifier("result-size")
                        .font(.headline).monospacedDigit()
                    if product.target > 0 {
                        Text(targetSummary)
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityIdentifier("result-target")
                    }
                    if product.misses > 0 {
                        Label(targetWarning, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(Color.toolboxWarning)
                            .accessibilityIdentifier("result-current-miss")
                    }
                    if let baseline = product.baseline, baseline != product.files.first {
                        GlassTabs(
                            "对比", selection: $original, options: [true, false],
                            title: { $0 ? tr("原版", "Original") : tr("结果", "Result") })
                    }
                }.padding(.horizontal)
            }
            if files.count == 1, let source = product.baseline, source.isPDF, let file = files.first,
               file.pathExtension.lowercased() == "docx" {
                WordComparison(source: source, output: file, quick: $quick, mixed: product.quality != nil)
            } else if let report = product.barcodes {
                BarcodeResults(report: report)
            } else if files.count == 1, let file = files.first, file.isPDF {
                let url = original ? (product.baseline ?? file) : file
                ResultPDFView(url: url).id(url)
            } else {
                List(Array(files.enumerated()), id: \.element) { index, file in
                    Button {
                        if file.pathExtension.lowercased() == "docx" {
                            wordSheet = WordSheet(url: file)
                        } else if QLPreviewController.canPreview(file as NSURL) {
                            quick = file
                        } else {
                            error = tr("系统无法预览此格式，可保存副本后分享。", "Preview unavailable. Save and share a copy.")
                        }
                    } label: {
                        HStack {
                            Thumbnail(url: file)
                            fileLabel(file, index: index)
                        }
                    }
                }.listStyle(.plain)
            }
            if let folder = product.archiveFolder {
                Button { exportingTree = true } label: {
                    Label(treeSaved ? tr("再次导出文件夹", "Export Folder Again") : tr("按原目录导出到文件", "Export Folder to Files"),
                          systemImage: "folder").frame(minHeight: 44)
                }
                .accessibilityIdentifier("archive-export-folder")
                .sheet(isPresented: $exportingTree) {
                    LocalExportPicker(url: folder) { [jobs = product.jobs] completed in
                        defer { withExtendedLifetime(jobs) {} }
                        if completed { treeSaved = true }
                        exportingTree = false
                    }
                }
            }
            if let commit, published == nil {
                VStack(spacing: 10) {
                    DocumentNameField(name: $name, files: files, sequenceStart: sequenceStart, surface: .toolboxSurface)
                    Button {
                        guard !saving, !original else { return }
                        let snapshot = name
                        saving = true
                        Task { @MainActor [jobs = product.jobs] in
                            defer {
                                withExtendedLifetime(jobs) {}
                                saving = false
                            }
                            do {
                                let base = try DocumentOutputName.base(snapshot, files: files, start: sequenceStart)
                                published = try await commit(base)
                                original = false
                            } catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        if saving {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Label(product.archiveFolder == nil ? tr("保存副本", "Save copy")
                                  : tr("逐个保存到本地副本", "Save Individual Copies"),
                                  systemImage: "folder.badge.plus")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 22)
                        }
                    }
                    .toolboxProminent().buttonBorderShape(.capsule).controlSize(.large)
                    .disabled(saving || original)
                    .accessibilityIdentifier("save")
                }.padding(.horizontal)
            } else {
                ShareLink(items: files) {
                    Label(tr("分享或存储到文件", "Share or Save to Files"), systemImage: "square.and.arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 22)
                }
                .toolboxProminent().buttonBorderShape(.capsule).controlSize(.large)
                .padding(.horizontal).disabled(original)
                .accessibilityIdentifier("share")
            }
            pdfActions
        }
        .padding(.bottom, 8)
        .background(ToolboxBackdrop())
        .navigationTitle(
            published != nil ? tr("已保存", "Saved") : saved?.names.first ?? tr("预览", "Preview")
        )
        .navigationBarTitleDisplayMode(.inline)
        .disabled(saving || shareTask != nil)
        .navigationBarBackButtonHidden(saving)
        .toolbar {
            if files.count == 1, let file = files.first, file.isPDF, !original {
                ToolbarItem(placement: .topBarTrailing) {
                    PrintAction(url: file, compact: true).disabled(saving || shareTask != nil)
                }
            }
        }
        .quickLookPreview($quick)
        .sheet(item: $wordSheet) { WordFullscreen(url: $0.url, mixed: product.quality != nil) }
        .problem($error)
    }
}
/// Conversion counts stay on the result sheet so the user can compare them
/// with the original PDF before saving the Word copy.
private struct WordQualityCard: View {
    let report: WordQualityReport
    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(tr("转换概览", "Summary"), systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(tr("共 \(report.pages) 页", "\(report.pages) pages"))
                    .font(.footnote.weight(.medium)).monospacedDigit()
                    .foregroundStyle(Color.toolboxDetail)
            }
            LazyVGrid(columns: columns, spacing: 10) {
                metricTile(tr("可编辑段落", "Editable paragraphs"), "\(report.editableParagraphs)",
                           accent: report.editableParagraphs > 0 ? Color.toolboxSuccess : Color.toolboxDetail)
                metricTile(tr("表格", "Tables"), "\(report.tables)", accent: .primary)
                metricTile(tr("图像块", "Image regions"), "\(report.nativeImages)", accent: .primary)
                metricTile(tr("矢量图形", "Vector shapes"), "\(report.vectorShapes)", accent: .primary)
            }
            if report.scannedPages > 0 {
                Label(tr("有 \(report.scannedPages) 页按图片保留。需要编辑时请改用整页识字。",
                         "\(report.scannedPages) pages are images. Use OCR to edit them."),
                      systemImage: "text.viewfinder")
                    .font(.footnote)
                    .foregroundStyle(Color.toolboxWarning)
            }
            ForEach(report.overflowWarnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Color.toolboxWarning)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .panelSurface(radius: 18)
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("word-quality-details")
    }

    private func metricTile(_ title: String, _ value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(accent)
            Text(title)
                .font(.caption)
                .foregroundStyle(Color.toolboxDetail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
