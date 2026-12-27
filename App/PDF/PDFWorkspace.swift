import SwiftUI
import UniformTypeIdentifiers

struct PDFWorkspace: View {
    @StateObject private var session = PDFSession()
    @State private var importing: ImportRoute?
    @State private var confirmingReset = false
    @State private var choosingRange = false
    @State private var range = ""
    @State private var preview: PDFLeaf?
    @State private var extractingTable = false
    @State private var dropTarget: UUID?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var book: PDFBook { session.book }
    private var empty: Bool { book.pages.isEmpty }
    private var count: Int { book.selected.isEmpty ? book.pages.count : book.selected.count }
    private var selected: Bool { !book.selected.isEmpty }
    private var pageToPreview: PDFLeaf? { book.selected.count == 1 ? book.selectedPages.first : nil }
    private var inlineNotice: Bool { typeSize.isAccessibilitySize || verticalSizeClass == .compact }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    if inlineNotice { ImportNotice(message: $session.importIssue) }
                    if empty {
                        group("整理页面") { welcome }
                        documentActions
                    } else {
                        pageControls
                        pages
                        if book.pages.count < PDFBook.limit {
                            ImportAlternatives(format: .pdf, route: $importing, receive: session.add)
                                .padding(.horizontal, 4)
                        }
                    }
                    Label("文件仅在本机处理。导出会创建副本，原文件保持不变。", systemImage: "lock")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                .id("pdf-workspace-start")
                .disabled(session.busy)
            }
            .onChange(of: empty) { proxy.scrollTo("pdf-workspace-start", anchor: .top) }
            .onChange(of: session.importIssue) {
                if inlineNotice && session.importIssue != nil {
                    proxy.scrollTo("pdf-workspace-start", anchor: .top)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !inlineNotice && session.importIssue != nil {
                ImportNotice(message: $session.importIssue)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.regularMaterial)
            }
        }
        .toolboxBottomBar(visible: session.busy || !empty) { actionBar }
        .background(ToolboxBackdrop())
        .navigationTitle("PDF 工具")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color.toolboxTint)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if session.book.canUndo || !empty {
                    Button { session.edit { $0.undo() } } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!book.canUndo || session.busy)
                    .accessibilityIdentifier("pdf-undo")
                    Menu {
                        Button { importing = .files } label: { Label("添加 PDF", systemImage: "doc.badge.plus") }
                            .disabled(book.pages.count >= PDFBook.limit)
                        Button { importing = .folder } label: { Label("按文件夹筛选", systemImage: "folder") }
                            .disabled(book.pages.count >= PDFBook.limit)
                        Button { session.edit { $0.reverse() } } label: {
                            Label("全部倒序", systemImage: "arrow.up.arrow.down")
                        }.disabled(book.pages.count < 2)
                        Divider()
                        Button(role: .destructive) { confirmingReset = true } label: {
                            Label("清空工作区", systemImage: "trash")
                        }
                    } label: { Label("更多", systemImage: "ellipsis.circle") }
                    .disabled(session.busy)
                }
            }
        }
        .modifier(DocumentImport(route: $importing, format: .pdf, multiple: true,
                                 issue: $session.importIssue, receive: session.add))
        .confirmationDialog("清空所有页面和撤销记录？原始文件会保留。", isPresented: $confirmingReset,
                            titleVisibility: .visible) {
            Button("清空工作区", role: .destructive) { session.reset() }
            Button("取消", role: .cancel) {}
        }
        .alert("按页码选择", isPresented: $choosingRange) {
            TextField("1, 3-5, 8", text: $range).keyboardType(.numbersAndPunctuation)
            Button("选择") { session.edit { try $0.select(range) } }
            Button("取消", role: .cancel) {}
        } message: { Text("使用当前页码，输入 1 到 \(book.pages.count) 之间的页码或范围。") }
        .alert("无法完成操作", isPresented: Binding(get: { session.failure != nil },
                                                     set: { if !$0 { session.failure = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(session.failure ?? "") }
        .sheet(item: $preview) { PDFPreview(leaf: $0) }
        .navigationDestination(isPresented: $extractingTable) {
            TableExtractorView(pages: book.tablePages)
        }
        .sheet(item: $session.output) { PDFOutputView(export: $0) }
        .sheet(item: $session.action) { request in
            Composer(launch: request).environment(DocumentLibrary())
        }
        .onAppear {
            #if DEBUG && targetEnvironment(simulator)
            PDFSample.startIfRequested(session)
            FileImportSample.preparePasteIfRequested()
            #endif
        }
        .onExitTool { session.cancel() }
    }

    private var welcome: some View {
        Panel {
            VStack(spacing: 12) {
                Button { importing = .files } label: {
                    Label("选择 PDF", systemImage: "doc.badge.plus")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .toolboxProminent().buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("pdf-import")
                ImportAlternatives(format: .pdf, route: $importing, receive: session.add)
                Divider()
                Text("合并、排序、旋转、删除或提取页面。最多 \(PDFBook.limit) 页，仅支持可编辑的未加密文件。")
                    .font(.footnote).foregroundStyle(Color.toolboxDetail)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 4)
        }
    }

    @ViewBuilder private var documentActions: some View {
        group("格式转换") {
            rows {
                NavigationLink { MediaJob.fromPDF.destination } label: {
                    actionLabel(MediaJob.fromPDF.rawValue, symbol: "photo", detail: "PNG、JPG、长图")
                }.accessibilityIdentifier("pdf-fromPDF")
                rule
                action(.word, detail: "DOCX")
                rule
                NavigationLink { MediaJob.toPDF.destination } label: {
                    actionLabel(MediaJob.toPDF.rawValue, symbol: "photo.stack", detail: "排序、纸张、大小")
                }.accessibilityIdentifier("pdf-toPDF")
                rule
                action(.extractText, detail: "TXT")
                rule
                NavigationLink { PDFDiffView() } label: {
                    actionLabel("PDF 差异对比", symbol: "arrow.left.arrow.right", detail: "原版与新版")
                }.accessibilityIdentifier("pdf-diff")
                rule
                NavigationLink { PDFPrivacyView() } label: {
                    actionLabel("PDF 隐私体检", symbol: "checkmark.shield", detail: "元数据与批注")
                }.accessibilityIdentifier("pdf-privacy")
                rule
                NavigationLink { PDFPageNumberView() } label: {
                    actionLabel("PDF 专业页码", symbol: "number", detail: "格式与位置")
                }.accessibilityIdentifier("pdf-number")
                rule
                NavigationLink { PDFStampView() } label: {
                    actionLabel("PDF 矢量印章", symbol: "seal", detail: "状态章与签章")
                }.accessibilityIdentifier("pdf-stamp")
                rule
                NavigationLink { TableExtractorView() } label: {
                    actionLabel("提取表格", symbol: "tablecells", detail: "Excel、CSV、Word")
                }.accessibilityIdentifier("pdf-table-source")
                rule
                action(.searchable, detail: "扫描件识字")
            }
        }
        group("页面与压缩") {
            rows {
                action(.compress)
                rule
                action(.split)
                rule
                action(.crop)
            }
        }
        group("水印与签名") {
            rows {
                action(.watermark, detail: "平铺或页眉页脚")
                rule
                action(.sign)
                rule
                action(.redact, detail: "去掉文字")
                rule
                action(.ink, detail: "从图片提取")
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.toolboxDetail)
                .padding(.leading, 16).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func rows<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .buttonStyle(PanelButtonStyle())
            .padding(.horizontal, 16).padding(.vertical, 4)
            .panelSurface()
    }

    private var rule: some View { Divider().padding(.leading, 40) }

    private func action(_ tool: DocumentTool, detail: String = "") -> some View {
        Button { session.action = DocumentLaunch(tool: tool) } label: {
            actionLabel(tool.name, symbol: tool.symbol, detail: detail)
        }.accessibilityIdentifier("pdf-action-" + tool.rawValue)
    }

    private func actionLabel(_ title: String, symbol: String, detail: String = "") -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 28).foregroundStyle(Color.toolboxTint)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(title).fixedSize()
                    Spacer(minLength: 0)
                    if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Color.toolboxDetail).fixedSize() }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Color.toolboxDetail) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading).foregroundStyle(.primary)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }.frame(minHeight: 50).padding(.vertical, 2).contentShape(Rectangle())
    }

    private var pageControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            ResponsiveRow {
                Text(selected ? "已选 \(book.selected.count) / \(book.pages.count) 页" : "共 \(book.pages.count) 页")
                    .font(.headline).monospacedDigit()
                Spacer(minLength: 0)
                Button { preview = pageToPreview } label: {
                    Label("预览", systemImage: "magnifyingglass")
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .disabled(pageToPreview == nil)
                .accessibilityLabel("预览所选页面")
                .accessibilityIdentifier("pdf-preview-selection")
                Button { range = ""; choosingRange = true } label: {
                    Text("按页码").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                Button { session.edit { $0.selectAll() } } label: {
                    Text(book.selected.count == book.pages.count ? "取消全选" : "全选")
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("pdf-all")
            }
            .font(.subheadline.weight(.medium))
            Text("点选页面，拖动排序。选中一页后可预览，下方「更多」有其他导出方式。")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private var pages: some View {
        let minimum: CGFloat = typeSize.isAccessibilitySize ? 145 : 98
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 12)], spacing: 16) {
            ForEach(Array(book.pages.enumerated()), id: \.element.id) { offset, leaf in
                tile(leaf, number: offset + 1)
            }
            if book.pages.count < PDFBook.limit {
                Button { importing = .files } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "plus").font(.title2)
                        Text("添加 PDF").font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 16))
                }
                .accessibilityIdentifier("pdf-add")
            }
        }
    }

    private func tile(_ leaf: PDFLeaf, number: Int) -> some View {
        let isSelected = book.selected.contains(leaf.id)
        return Button { session.edit { $0.toggle(leaf.id) } } label: {
            PDFPageTile(leaf: leaf, number: number, selected: isSelected)
                .opacity(dropTarget == leaf.id ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(number) 页，\(leaf.name)，原第 \(leaf.index + 1) 页")
        .accessibilityValue((isSelected ? "已选" : "未选") + "，旋转 \(leaf.rotation) 度")
        .accessibilityIdentifier("pdf-page-\(number)")
        .accessibilityAction(named: Text("预览页面")) { preview = leaf }
        .contextMenu {
            Button { preview = leaf } label: { Label("放大预览", systemImage: "magnifyingglass") }
            Button { move(leaf, index: number - 2) } label: { Label("前移一页", systemImage: "arrow.left") }
                .disabled(number == 1)
            Button { move(leaf, index: number) } label: { Label("后移一页", systemImage: "arrow.right") }
                .disabled(number == book.pages.count)
        }
        .draggable(leaf.id.uuidString)
        .dropDestination(for: String.self) { tokens, _ in
            guard !session.busy, let token = tokens.first, let id = UUID(uuidString: token),
                  book.pages.contains(where: { $0.id == id }), id != leaf.id else { return false }
            session.edit { $0.move(id, to: leaf.id) }
            return true
        } isTargeted: { targeted in
            if targeted { dropTarget = leaf.id }
            else if dropTarget == leaf.id { dropTarget = nil }
        }
    }

    private func move(_ leaf: PDFLeaf, index: Int) {
        guard book.pages.indices.contains(index) else { return }
        let destination = book.pages[index].id
        session.edit { $0.move(leaf.id, to: destination) }
    }

    @ViewBuilder private var actionBar: some View {
        if session.busy {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.isCancelling ? "正在取消…" : session.status)
                        .font(.subheadline).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("pdf-export-progress")
                    if let progress = session.progress, !session.isCancelling {
                        WorkProgressView(progress: progress)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("取消") { session.cancel() }.frame(minWidth: 44, minHeight: 44)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(session.isCancelling)
            }
        } else {
            ResponsiveRow {
                HStack(spacing: 2) {
                    iconButton("顺时针旋转", "rotate.right", "pdf-rotate") { session.edit { $0.rotate() } }
                    iconButton("复制所选", "plus.square.on.square", "pdf-copy") { session.edit { try $0.duplicate() } }
                    iconButton("移除所选", "trash", "pdf-remove") { session.edit { $0.remove() } }
                }
                .disabled(!selected)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Button { session.export(.combined) } label: {
                        Text(selected ? "导出所选" : "导出全部")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .toolboxProminent().buttonBorderShape(.capsule)
                    .accessibilityIdentifier("pdf-export")
                    Menu {
                        Section("按当前顺序导出 \(count) 页") {
                            Button { session.export(.split) } label: { Label("逐页拆分", systemImage: "scissors") }
                            Menu {
                                Button("自动优化") { session.export(.compressed) }
                                Button("指定大小压缩") { session.prepare(.compress) }
                            } label: {
                                Label("压缩 PDF", systemImage: "arrow.down.right.and.arrow.up.left")
                            }
                        }
                        Section("格式转换") {
                            Button { session.export(.images) } label: {
                                Label(PDFOutput.images.rawValue, systemImage: "photo.stack")
                            }
                            .accessibilityIdentifier("pdf-export-images")
                            Button { session.prepare(.jpg) } label: {
                                Label(DocumentTool.jpg.name, systemImage: DocumentTool.jpg.symbol)
                            }
                            .accessibilityIdentifier("pdf-export-jpg")
                            Button { session.prepare(.long) } label: {
                                Label(DocumentTool.long.name, systemImage: DocumentTool.long.symbol)
                            }
                            .accessibilityIdentifier("pdf-export-long")
                            Button { session.export(.searchable) } label: {
                                Label(PDFOutput.searchable.rawValue, systemImage: "doc.text.magnifyingglass")
                            }
                            .accessibilityIdentifier("pdf-export-searchable")
                            Button { session.prepare(.word) } label: { Label("PDF 转 Word", systemImage: "doc.text") }
                                .accessibilityIdentifier("pdf-export-word")
                            Button { session.export(.text) } label: { Label("提取文字", systemImage: "text.alignleft") }
                            Button {
                                if count > TableReader.limit {
                                    session.failure = "一次最多提取 \(TableReader.limit) 页。请先勾选需要的页面，或点「按页码」选择范围。"
                                } else {
                                    extractingTable = true
                                }
                            } label: { Label("提取表格", systemImage: "tablecells") }
                                .accessibilityIdentifier("pdf-table")
                        }
                        Section("裁剪、水印与签名") {
                            ForEach([DocumentTool.crop, .watermark, .sign, .redact]) { tool in
                                Button(tool.name, systemImage: tool.symbol) { session.prepare(tool) }
                            }
                        }
                    } label: {
                        if typeSize.isAccessibilitySize {
                            Label("更多导出方式", systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly).frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        } else {
                            HStack(spacing: 4) {
                                Text("更多")
                                Image(systemName: "chevron.down").font(.caption.bold())
                            }
                            .font(.subheadline.weight(.medium))
                            .frame(minWidth: 52, minHeight: 44).contentShape(Rectangle())
                        }
                    }
                    .accessibilityLabel("更多导出方式")
                    .accessibilityIdentifier("pdf-export-options")
                }
            }
        }
    }

    private func iconButton(_ title: String, _ icon: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).labelStyle(.iconOnly)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier(id)
    }
}

private struct PDFOutputView: View {
    let export: PDFExport
    @Environment(\.dismiss) private var dismiss
    @State private var request: DocumentLaunch?
    @State private var share = false

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                    Text("已生成 \(export.files.count) 个文件").font(.title3.bold())
                    Text(export.files.count == 1 ? export.files[0].url.lastPathComponent
                         : (export.mode == .images ? "每页一张 PNG 图片" : "每页一个 PDF"))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("pdf-output-detail")
                    if let original = export.originalBytes {
                        Text("原件 \(size(original))  →  输出 \(size(export.bytes))")
                        if export.bytes >= original { Text("文件未变小，已保留原件副本。").foregroundStyle(.secondary) }
                    } else {
                        Text(size(export.bytes)).monospacedDigit()
                    }
                    Button { share = true } label: {
                        Label("存到文件或分享", systemImage: "square.and.arrow.up")
                            .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 24)
                    }
                    .toolboxProminent().controlSize(.large)
                    .buttonBorderShape(.capsule).accessibilityIdentifier("pdf-share")
                    if !export.files.isEmpty && export.files.allSatisfy({ $0.url.isPDF }) {
                        Menu {
                            ForEach([DocumentTool.compress,.crop,.watermark,.sign,.long,.jpg,.store]) { tool in
                                Button(tool.name, systemImage:tool.symbol) {
                                    request = DocumentLaunch(tool:tool,files:export.files.map(\.url))
                                }
                            }
                        } label: { Label("继续处理或保存在本机", systemImage:"wand.and.stars") }
                    }
                    if export.mode == .images {
                        SaveImagesButton(files: export.files, folder: export.folder)
                    }
                    if export.mode == .searchable {
                        Text("保留已有文字，扫描页在本机识别。空白或未识别出文字的页面仍保留原样，请核对结果。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if export.mode == .text {
                        Text("没有文字层的页面会在本机识别，请核对标记的页面。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("导出结果是临时文件，请在关闭前保存。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center).padding(22)
            }
            .navigationTitle(export.mode.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.accessibilityIdentifier("pdf-output-close") } }
        }
        .presentationDetents([.medium, .large])
        .sheet(item:$request) { launch in Composer(launch:launch).environment(DocumentLibrary()) }
        .sheet(isPresented: $share) { MediaShare(files: export.files.map(\.url)) }
    }
}
