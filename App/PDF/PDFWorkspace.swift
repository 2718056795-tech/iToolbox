import SwiftUI
import UniformTypeIdentifiers

struct PDFWorkspace: View {
    private let pagesOnly: Bool

    init(pagesOnly: Bool = false) {
        self.pagesOnly = pagesOnly
    }

    @StateObject private var session = PDFSession()
    @State private var importing: ImportRoute?
    @State private var confirmingReset = false
    @State private var choosingRange = false
    @State private var range = ""
    @State private var preview: PDFLeaf?
    @State private var extractingTable = false
    @State private var dropTarget: UUID?
    @State private var appendBelowViewport = false
    @State private var appendStart: Int?
    @State private var toolQuery = ""
    @ScaledMetric(relativeTo: .body) private var rowIconEdge: CGFloat = 29
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var book: PDFBook { session.book }
    private var empty: Bool { book.pages.isEmpty }
    private var count: Int { book.selected.isEmpty ? book.pages.count : book.selected.count }
    private var selected: Bool { !book.selected.isEmpty }
    private var pageToPreview: PDFLeaf? { book.selected.count == 1 ? book.selectedPages.first : nil }
    private var inlineNotice: Bool { typeSize.isAccessibilitySize || verticalSizeClass == .compact }
    private var dividerInset: CGFloat { min(40, rowIconEdge) + 12 }

    private var visibleGroups: [Tool.FileRow] {
        let key = ToolSearchQuery.key(toolQuery)
        guard !key.isEmpty else { return Tool.pdfGroups }
        return Tool.pdfGroups.compactMap { section in
            if section.title.localizedCaseInsensitiveContains(key) { return section }
            let matched = section.tools.filter { $0.matches(key) }
            return matched.isEmpty ? nil : Tool.FileRow(section.title, tools: matched)
        }
    }

    private func receive(_ items: [ImportItem]) {
        guard !session.busy else { return }
        appendStart = empty || items.isEmpty ? nil : book.pages.count
        session.add(items)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    if inlineNotice { ImportNotice(message: $session.importIssue) }
                    if empty {
                        if pagesOnly {
                            welcome
                        } else if visibleGroups.isEmpty {
                            ContentUnavailableView.search(text: toolQuery)
                        } else {
                            ForEach(visibleGroups) { section in
                                group(section.title) { actions(in: section) }
                            }
                        }
                    } else {
                        pageControls
                        pages
                        if book.pages.count < PDFBook.limit {
                            ImportAlternatives(format: .pdf, route: $importing, receive: receive)
                                .padding(.horizontal, 4)
                                .id("pdf-append-controls")
                                .onGeometryChange(for: Bool.self) { geometry in
                                    guard let viewport = geometry.bounds(of: .scrollView) else { return false }
                                    return viewport.maxY < geometry.size.height - 1
                                } action: { appendBelowViewport = $0 }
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
            .scrollBounceBehavior(.always, axes: .vertical)
            .onChange(of: empty) { proxy.scrollTo("pdf-workspace-start", anchor: .top) }
            .onChange(of: session.busy) { _, busy in
                guard !busy, let index = appendStart else { return }
                appendStart = nil
                // Keep selection and undo intact. Show the first appended page
                // unless an inline warning needs to stay in view.
                if book.pages.indices.contains(index), !inlineNotice || session.importIssue == nil {
                    proxy.scrollTo(book.pages[index].id, anchor: .center)
                }
            }
            .onChange(of: session.importIssue) {
                if inlineNotice && session.importIssue != nil {
                    proxy.scrollTo("pdf-workspace-start", anchor: .top)
                }
            }
            .toolbar {
                if !empty && book.pages.count < PDFBook.limit && appendBelowViewport {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            proxy.scrollTo("pdf-append-controls", anchor: .bottom)
                        } label: {
                            Label(tr("前往页尾添加 PDF", "Go to the end to add a PDF"), systemImage: "arrow.down.to.line")
                        }
                        .accessibilityIdentifier("pdf-jump-to-add")
                        .disabled(session.busy)
                    }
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
        .navigationTitle(pagesOnly ? Tool.pdfPages.info.name : Tool.pdf.info.name)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(PDFToolSearch(enabled: !pagesOnly, query: $toolQuery))
        .tint(Color.toolboxTint)
        .loadedWorkspace(active: !empty, trashTitle: selected ? "删除所选页面" : "清空工作区",
                         trashIdentifier: "pdf-trash",
                         back: { confirmingReset = true },
                         trash: {
                             if selected { session.edit { $0.remove() } }
                             else { confirmingReset = true }
                         })
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if session.book.canUndo || !empty {
                    Button { session.edit { $0.undo() } } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!book.canUndo || session.busy)
                    .accessibilityIdentifier("pdf-undo")
                    Menu {
                        Button { session.edit { $0.undo() } } label: {
                            Label("撤销", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(!book.canUndo || session.busy)
                        .accessibilityIdentifier("pdf-undo")
                        Button { session.edit { $0.reverse() } } label: {
                            Label("全部倒序", systemImage: "arrow.up.arrow.down")
                        }.disabled(book.pages.count < 2)
                    } label: { Label("更多", systemImage: "ellipsis.circle") }
                    .disabled(session.busy)
                }
            }
        }
        .modifier(DocumentImport(route: $importing, format: .pdf, multiple: true,
                                 issue: $session.importIssue, receive: receive))
        .alert("清空所有页面和撤销记录？原始文件会保留。", isPresented: $confirmingReset) {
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
            PDFContinuation(request: request)
        }
        .sheet(item: $session.toolLaunch) { launch in
            NavigationStack {
                launch.destination
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("关闭", "Close")) { session.toolLaunch = nil }
                                .accessibilityIdentifier("pdf-tool-close")
                        }
                    }
            }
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
            VStack(spacing: 10) {
                if !pagesOnly {
                    Text(Tool.pdfPages.info.name).font(.headline)
                }
                Button { importing = .files } label: {
                    Label("选择 PDF", systemImage: "doc.badge.plus")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .toolboxProminent().buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("pdf-import")
                ImportAlternatives(format: .pdf, route: $importing, receive: receive)
                Divider()
                Text("可排序、旋转、删除或提取页面。最多 \(PDFBook.limit) 页，仅支持可编辑的未加密文件。")
                    .font(.footnote).foregroundStyle(Color.toolboxDetail)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func actions(in section: Tool.FileRow) -> some View {
        // The organizer already has the import controls here. Search opens that same panel directly.
        if section.tools.contains(.pdfPages) { welcome }
        let links = section.tools.filter { $0 != .pdfPages }
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(links, id: \.self) { tool in
                    if tool != links.first {
                        Divider().padding(.leading, dividerInset)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    ToolLink(tool: tool, launch: $session.action, rowStyle: true) {
                        actionLabel(tool)
                    }
                    .accessibilityIdentifier(tool.pdfIdentifier)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .panelSurface()
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.toolboxDetail)
                .padding(.leading, 16).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func actionLabel(_ tool: Tool) -> some View {
        let info = tool.info
        return HStack(spacing: 12) {
            ToolIcon(tool: tool)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(info.name).font(.body.weight(.medium)).fixedSize()
                    Spacer(minLength: 0)
                    Text(info.detail).font(.subheadline).foregroundStyle(Color.toolboxDetail).fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.name).font(.body.weight(.medium))
                    Text(info.detail).font(.subheadline).foregroundStyle(Color.toolboxDetail)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading).foregroundStyle(.primary)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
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
                .accessibilityHint(selected
                    ? tr("追加到末尾，保留当前选页。", "Append at the end and keep the current selection.")
                    : tr("追加到末尾", "Append at the end"))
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
                        Section("页面与压缩 · 按当前顺序导出 \(count) 页") {
                            Button { session.export(.split) } label: { Label("逐页拆分", systemImage: "scissors") }
                            Button(DocumentTool.crop.name, systemImage: DocumentTool.crop.symbol) { session.prepare(.crop) }
                            Menu {
                                Button("自动优化") { session.export(.compressed) }
                                Button("指定大小压缩") { session.prepare(.compress) }
                            } label: {
                                Label("压缩 PDF", systemImage: "arrow.down.right.and.arrow.up.left")
                            }
                        }
                        Section("格式转换") {
                            Button { session.prepare(.png) } label: {
                                Label(tr("PDF 转图片", "PDF to Images"), systemImage: "photo.stack")
                            }
                            .accessibilityIdentifier("pdf-export-images")
                            Button { session.prepare(.word) } label: { Label("PDF 转 Word", systemImage: "doc.text") }
                                .accessibilityIdentifier("pdf-export-word")
                            Button(DocumentTool.slides.name, systemImage: DocumentTool.slides.symbol) {
                                session.prepare(.slides)
                            }.accessibilityIdentifier("pdf-export-slides")
                            Button { session.export(.text) } label: { Label("提取文字", systemImage: "text.alignleft") }
                        }
                        Section("识别与表格") {
                            Button { session.export(.searchable) } label: {
                                Label(PDFOutput.searchable.rawValue, systemImage: "doc.text.magnifyingglass")
                            }
                            .accessibilityIdentifier("pdf-export-searchable")
                            Button(DocumentTool.barcodes.name, systemImage: DocumentTool.barcodes.symbol) {
                                session.prepare(.barcodes)
                            }.accessibilityIdentifier("pdf-read-codes")
                            Button {
                                if count > TableReader.limit {
                                    session.failure = "一次最多提取 \(TableReader.limit) 页。请先勾选需要的页面，或点「按页码」选择范围。"
                                } else {
                                    extractingTable = true
                                }
                            } label: { Label("提取表格", systemImage: "tablecells") }
                                .accessibilityIdentifier("pdf-table")
                        }
                        Menu {
                            ForEach(DocumentTool.pageLayoutTools) { tool in
                                Button(tool.name, systemImage: tool.symbol) { session.prepare(tool) }
                                    .accessibilityIdentifier("pdf-layout-" + tool.rawValue)
                            }
                        } label: { Label("排版与打印", systemImage: "printer") }
                        Section("标注与签署") {
                            Button(tr("PDF 专业页码", "PDF page numbers"), systemImage: Tool.pdfNumber.info.symbol) {
                                session.prepare(.number)
                            }.accessibilityIdentifier("pdf-export-number")
                            Button(tr("PDF 矢量印章", "PDF stamp"), systemImage: Tool.pdfStamp.info.symbol) {
                                session.prepare(.stamp)
                            }.accessibilityIdentifier("pdf-export-stamp")
                            ForEach([DocumentTool.watermark, .sign]) { tool in
                                Button(tool.name, systemImage: tool.symbol) { session.prepare(tool) }
                            }
                        }
                        Section("核对与隐私") {
                            Button(tr("差异对比 · 用作原版", "Compare · Use as Original"), systemImage: Tool.pdfDiff.info.symbol) {
                                session.prepare(.diff)
                            }.accessibilityIdentifier("pdf-export-diff")
                            Button(session.canInspectOriginal
                                   ? tr("隐私体检 · 完整原件", "Privacy Check · Full Original")
                                   : tr("隐私体检需要单份未调整的完整原件", "Privacy Check Requires One Unedited Original"),
                                   systemImage: Tool.pdfPrivacy.info.symbol) {
                                session.prepare(.privacy)
                            }
                            .disabled(!session.canInspectOriginal)
                            .accessibilityIdentifier("pdf-export-privacy")
                            Button(DocumentTool.redact.name, systemImage: DocumentTool.redact.symbol) { session.prepare(.redact) }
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

private extension Tool {
    var pdfIdentifier: String {
        switch self {
        case .pdfImages: return "pdf-fromPDF"
        case .imagesPDF: return "pdf-toPDF"
        case .pdfDiff: return "pdf-diff"
        case .pdfPrivacy: return "pdf-privacy"
        case .pdfNumber: return "pdf-number"
        case .pdfStamp: return "pdf-stamp"
        case .table: return "pdf-table-source"
        default: return "pdf-action-" + (info.editor?.rawValue ?? rawValue)
        }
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
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(Color.toolboxSuccess)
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
                    if export.files.count == 1, let file = export.files.first, file.url.isPDF {
                        PrintAction(url: file.url)
                    }
                    if !export.files.isEmpty && export.files.allSatisfy({ $0.url.isPDF }) {
                        Menu {
                            Button(tr("PDF 转图片", "PDF to Images"), systemImage: "photo.stack") {
                                request = DocumentLaunch(tool: .png, files: export.files.map(\.url),
                                                         sourceFolder: export.folder)
                            }
                            ForEach(ComposerPDFResult.workspaceTools(single: export.files.count == 1)) { tool in
                                Button(tool.name, systemImage: tool.symbol) {
                                    request = DocumentLaunch(tool: tool, files: export.files.map(\.url),
                                                             sourceFolder: export.folder)
                                }
                                .accessibilityIdentifier("pdf-next-" + tool.rawValue)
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
        .sheet(item: $request) { PDFContinuation(request: $0) }
        .sheet(isPresented: $share) { MediaShare(files: export.files.map(\.url), folder: export.folder) }
    }
}

/// Share the same format selector, previews and save actions as the
/// standalone PDF-to-images tool, retaining the exact page snapshot.
private struct PDFContinuation: View {
    let request: DocumentLaunch

    var body: some View {
        if [.png, .jpg, .long].contains(request.tool) {
            NavigationStack {
                MediaWorkbench(pdfSelection: request)
                    .navigationTitle(tr("PDF 转图片", "PDF to Images"))
            }
        } else {
            Composer(launch: request).environment(DocumentLibrary())
        }
    }
}

private struct PDFToolSearch: ViewModifier {
    let enabled: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $query, prompt: tr("搜索 PDF 工具", "Search PDF tools"))
        } else {
            content
        }
    }
}
