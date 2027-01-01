import ImageIO
import PDFKit
import PencilKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PageSorter: View {
    @State var book: PDFBook
    var export: ([PDFLeaf]) -> Void
    var body: some View {
        List {
            Section {
                HStack {
                    Button(tr("全选", "All")) { book.selectAll() }
                    Spacer()
                    Button(tr("旋转", "Rotate"), systemImage: "rotate.right") { book.rotate() }.disabled(
                        book.selected.isEmpty)
                    Spacer()
                    Button(tr("删除", "Delete"), systemImage: "trash", role: .destructive) { book.remove() }
                        .disabled(book.selected.isEmpty || book.selected.count == book.pages.count)
                    Spacer()
                    Button(tr("撤销", "Undo"), systemImage: "arrow.uturn.backward") { book.undo() }.disabled(
                        !book.canUndo)
                }.buttonStyle(.borderless).labelStyle(.iconOnly)
            }
            ForEach(book.pages) { leaf in
                Button {
                    book.toggle(leaf.id)
                } label: {
                    HStack {
                        Image(systemName: book.selected.contains(leaf.id) ? "checkmark.circle.fill" : "circle")
                        Thumbnail(url: leaf.file, page: leaf.index).rotationEffect(.degrees(Double(leaf.rotation)))
                            .padding(.horizontal, 6)
                        Text(leaf.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.primary)
                        Spacer()
                        Text("\(leaf.index+1)").monospacedDigit()
                    }
                }.buttonStyle(.borderless)
            }.onMove { from, to in
                if let i = from.first { book.move(book.pages[i].id, to: book.pages[to > i ? to - 1 : to].id) }
            }
        }.environment(\.editMode, .constant(.active))
            .navigationTitle(tr("整理页面", "Pages"))
            .safeAreaInset(edge: .bottom) {
                Button {
                    export(book.selected.isEmpty ? book.pages : book.selectedPages)
                } label: {
                    Text(
                        book.selected.isEmpty
                            ? tr("导出全部", "Export all") : tr("提取所选", "Extract selected") + " · \(book.selected.count)"
                    ).frame(maxWidth: .infinity)
                }.prominent().padding()
            }
    }
}
/// Keep corrections, the selected table, format and join setting alive while
/// looking at an export. Leaving Quick Look or cancelling Save is reversible.
struct WorkflowTableReview: View {
    @Bindable var session: DocumentSession
    @Binding var tables: [ReviewTable]
    let name: String
    let operation: String
    let onPublished: (@MainActor (DocumentRecord) async -> Void)?
    @Environment(DocumentLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var changed = false
    @State private var saved = false
    @State private var output: Output?

    private struct Output: Hashable {
        let id = UUID()
        let product: DocumentProduct
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    var body: some View {
        GridReview(items: $tables, changed: $changed, export: makePreview)
            .disabled(session.work != nil)
            .safeAreaInset(edge: .bottom) {
                if session.work != nil {
                    HStack {
                        ProgressView(session.progress)
                        Button(tr("取消", "Cancel")) { session.cancel() }
                    }.padding().background(.regularMaterial)
                }
            }
            .problem($session.failure)
            .navigationDestination(item: $output) { preview in
                ResultPreview(product: preview.product, commit: { base in
                    // A spreadsheet does not preserve the original scans.
                    let record = try await session.publish(preview.product.files, captures: [],
                                                           name: base, operation: operation)
                    changed = false
                    saved = true
                    await onPublished?(record)
                    await library.reload()
                    return record
                }, name: name, saving: $session.saving)
                .toolbar {
                    if saved {
                        Button(tr("完成", "Done")) { dismiss() }.disabled(session.busy)
                            .accessibilityIdentifier("table-review-done")
                    }
                }
            }
    }

    private func makePreview(_ sheets: [ExtractedTable], _ format: TableOutput, _ calculateFormattedNumbers: Bool) {
        guard output == nil else { return }
        session.tablePreview(sheets, as: format, calculateFormattedNumbers: calculateFormattedNumbers) { result in
            saved = false
            output = Output(product: result)
        }
    }
}

extension DocumentSession {
    /// The preview owns its export independently. Do not replace the source
    /// grid or its files when the user may still go back and correct a cell.
    func tablePreview(_ sheets: [ExtractedTable], as format: TableOutput,
                      calculateFormattedNumbers: Bool = false,
                      ready: @escaping @MainActor (DocumentProduct) -> Void) {
        guard !busy, preview?.tables.isEmpty == false else { return }
        let earlierMiss = preview?.missed == true
        start { folder, _ in
            try await Composer.workbook(sheets, format, folder, calculateFormattedNumbers: calculateFormattedNumbers)
        } commit: { product in
            var result = product
            result.earlierMiss = result.earlierMiss || earlierMiss
            ready(result)
        }
    }
}

struct GridReview: View {
    @Binding var items: [ReviewTable]
    @Binding var changed: Bool
    var export: ([ExtractedTable], TableOutput, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var format: TableOutput = .excel
    @State private var calculateFormattedNumbers = false
    @State private var join = false
    @State private var source: UIImage?
    @State private var zoom: CGFloat = 1
    @State private var discard = false
    @State private var exportCheck: TableExportCheck?
    @FocusState private var editing: ExtractedTable.Position?

    var body: some View {
        VStack {
            HStack {
                Picker(tr("表", "Table"), selection: $index) {
                    ForEach(items.indices, id: \.self) { i in
                        Text(items[i].table.reviewTitle).tag(i)
                    }
                }
                .pickerStyle(.menu)
                GlassTabs("输出格式", selection: $format, options: TableOutput.allCases, title: { $0.shortTitle })
                    .accessibilityValue(format.shortTitle)
            }.padding(.horizontal)
            if let source, editing == nil {
                GeometryReader { geo in
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: source).resizable().scaledToFit()
                            .frame(width: geo.size.width * zoom, height: geo.size.height * zoom)
                    }.onTapGesture(count: 2) { zoom = zoom > 1 ? 1 : 2.5 }
                }.frame(height: 180)
            }
            Text(
                items[index].table.estimated
                    ? tr("估算行列，请逐格检查", "Estimated layout. Check all cells.")
                    : tr("点按单元格校正，双击原图放大", "Edit cells. Double-tap the source to zoom.")
            )
            .foregroundStyle(.secondary).font(.footnote)
            TableReviewNotice(table: items[index].table) {
                items[index].table.unmergeConflicts()
                changed = true
            }
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 0) {
                    ForEach(items[index].table.rows.indices, id: \.self) { row in
                        HStack(spacing: 0) {
                            Text("\(row+1)").font(.caption).foregroundStyle(.secondary).frame(width: 36)
                            ForEach(0..<items[index].table.width, id: \.self) { col in
                                reviewCell(row, col)
                            }
                        }
                    }
                }
            }.id(index)
            if format == .excel && editing == nil {
                TableCalculationToggle(enabled: $calculateFormattedNumbers).padding(.horizontal)
            }
            if items.count > 1 {
                Toggle("合并相同表头，去掉重复首行", isOn: $join)
                    .font(.footnote).padding(.horizontal)
                if join && ExtractedTable.joined(items.map(\.table)) == nil {
                    Text(tr("列数、首行文字及合并范围须一致，总计不超过 500 行。",
                            "Match columns, header text and spans. Limit 500 rows.")).font(.caption)
                }
            }
            Button(tr("确认导出", "Confirm export")) {
                editing = nil
                if let check = TableExportCheck(items.map(\.table)) { exportCheck = check }
                else { send() }
            }.prominent()
            .disabled(join && !items.contains(where: { !$0.table.conflictingMerges.isEmpty }) &&
                      ExtractedTable.joined(items.map(\.table)) == nil)
            .accessibilityIdentifier("table-confirm-export")
        }.navigationTitle(tr("核对表格", "Review tables")).padding(.bottom)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("取消", "Cancel")) {
                        editing = nil
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                        if changed { discard = true } else { dismiss() }
                    }.accessibilityIdentifier("table-review-cancel")
                        // Popovers may omit cancel-role buttons. Give both
                        // choices a visible, keyboard-accessible control.
                        .alert(tr("放弃未导出的表格修改？", "Discard unexported table edits?"),
                               isPresented: $discard) {
                            Button(tr("放弃修改", "Discard edits"), role: .destructive) { dismiss() }
                            Button(tr("继续核对", "Keep reviewing"), role: .cancel) {}
                        }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(tr("收起", "Done")) { editing = nil }
                }
            }
            .tableExportAlert($exportCheck, selection: $index) { _ in send() }
            .task(id: index) {
                let item = items[index]
                editing = nil
                source = nil
                let image = try? await TableReader().preview(item.input)
                if !Task.isCancelled {
                    source = image.map { UIImage(cgImage: $0) }
                    zoom = 1
                }
            }
    }

    private func send() {
        let tables = items.map(\.table)
        if join {
            if let merged = ExtractedTable.joined(tables) { export([merged], format, calculateFormattedNumbers) }
        } else { export(tables, format, calculateFormattedNumbers) }
    }

    private func reviewCell(_ row: Int, _ col: Int) -> some View {
        let sheet = index
        let position = ExtractedTable.Position(row: row, column: col)
        let flagged = items[sheet].table.flagged.contains(position)
        let label = "\(row + 1), \(col + 1)" + (flagged ? tr("，请核对", ", check reading") : "")
        return HStack(spacing: 4) {
            TextField("", text: Binding(
                get: { items[sheet].table.rows[row][col] },
                set: { text in
                    guard text != items[sheet].table.rows[row][col] else { return }
                    changed = true
                    items[sheet].table.correct(position, to: text)
                }))
                .focused($editing, equals: position)
                .autocorrectionDisabled().accessibilityLabel(label)
                .accessibilityIdentifier("table-review-\(sheet)-\(row)-\(col)")
            // Correcting a reading clears its warning on the first keystroke.
            // Let the field grow at its trailing edge without moving the text.
            if flagged {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.toolboxWarning)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 126, height: 44).padding(.horizontal, 6)
        .background(flagged ? Color.toolboxWarning.opacity(0.08) : .clear)
        .border(.quaternary)
    }
}

struct InkPad: UIViewRepresentable {
    let pad: PKCanvasView
    func makeUIView(context: Context) -> PKCanvasView {
        pad.drawingPolicy = .anyInput
        pad.tool = PKInkingTool(.pen, color: .black, width: 3)
        pad.overrideUserInterfaceStyle = .light
        pad.backgroundColor = .white
        return pad
    }
    func updateUIView(_ view: PKCanvasView, context: Context) {}
}
extension DocumentSession {
    // Use the same cancellation and commit boundary as processing. While the
    // reader is active the editor locks every other source of signature ink.
    func importSignature(_ file: URL, into ink: Binding<Data?>) {
        guard !busy else { return }
        // A provider may reclaim its temporary URL immediately after the
        // picker callback. Retain this selection before the first suspension.
        let item = ImportItem.document(file, format: .images)
        ink.wrappedValue = nil
        start { folder, progress in
            try await Self.signaturePNG(item, in: folder, progress: progress)
        } commit: { data in
            if ink.wrappedValue == nil { ink.wrappedValue = data }
        }
    }

    nonisolated private static func signaturePNG(_ item: ImportItem, in folder: URL,
                                                  progress: Progress) async throws -> Data {
        try PDFProcessor.check(progress)
        let file = try await item.copy(into: folder).url
        defer { DocumentDisk.clean(file) }
        try PDFProcessor.check(progress)
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let type = CGImageSourceGetType(source), (type as String) == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1
        else { throw DocumentIssue("请选择单张 PNG 签名。", "Choose a single-frame PNG signature.") }
        let image = try Imaging.decode(file, edge: 1300)
        try PDFProcessor.check(progress)
        guard let data = image.pngData() else { throw DocumentIssue.write }
        try PDFProcessor.check(progress)
        return data
    }
}

struct SignOptions: View {
    @Binding var step: DocumentStep
    @State private var session: DocumentSession
    @State private var pad = PKCanvasView()
    @State private var error: String?
    @State private var keys: [URL] = []
    @State private var removal: SignatureStore.Removal?
    @State private var thumbnailRevision = UUID()
    @State private var picking = false
    private let store = SignatureStore.local

    init(step: Binding<DocumentStep>, session: DocumentSession?) {
        _step = step
        _session = State(initialValue: session ?? DocumentSession())
    }

    func refresh() {
        do { keys = try store.list() } catch { self.error = error.localizedDescription }
    }

    private func removalFailed(_ failure: Error) {
        error = failure.localizedDescription
        // A replacement can have the same URL as the cached thumbnail.
        thumbnailRevision = UUID()
        refresh()
    }
    var body: some View {
        Section(tr("签名笔迹", "Signature")) {
            InkPad(pad: pad).frame(height: 140).clipShape(.rect(cornerRadius: 8))
            HStack {
                Button(tr("清空", "Clear")) {
                    guard !session.busy else { return }
                    pad.drawing = PKDrawing()
                    step.ink = nil
                }
                Spacer()
                Button(tr("采用手写", "Use drawing")) {
                    guard !session.busy else { return }
                    let rect = pad.drawing.bounds
                    if !rect.isEmpty && !rect.isNull {
                        step.ink = pad.drawing.image(from: rect.insetBy(dx: -4, dy: -4), scale: 3).pngData()
                    }
                }
                Spacer()
                Button(tr("导入 PNG", "Import PNG")) {
                    guard !session.busy else { return }
                    // The system picker need not call its completion on cancel.
                    step.ink = nil
                    picking = true
                }
            }.buttonStyle(.borderless)
            if let data = step.ink, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().frame(height: 60).background(Color.white)
                Button(tr("存为常用签名", "Save signature")) {
                    do {
                        try store.save(data)
                        refresh()
                    } catch { self.error = error.localizedDescription }
                }
            }
            ForEach(keys, id: \.self) { url in
                Button {
                    guard !session.busy else { return }
                    step.ink = nil
                    do { step.ink = try store.read(url) }
                    catch { self.error = error.localizedDescription }
                } label: {
                    Thumbnail(url: url).background(.white)
                }
                .accessibilityLabel(tr("使用常用签名", "Use saved signature"))
                .accessibilityIdentifier("use-signature")
                .swipeActions(allowsFullSwipe: false) {
                    Button(tr("移除", "Remove")) {
                        guard !session.busy else { return }
                        do { removal = try store.prepareRemoval(url) }
                        catch { removalFailed(error) }
                    }.tint(.red)
                }
            }.id(thumbnailRevision)
            Stepper(tr("页码", "Page") + " \(step.page)", value: $step.page, in: 1...500)
        }.disabled(session.busy)
            .onAppear { refresh() }
            .alert(tr("从常用签名中移除？", "Remove saved signature?"), isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }
            ), presenting: removal) { item in
                Button(tr("移除", "Remove"), role: .destructive) {
                    guard !session.busy else { return }
                    do {
                        try store.confirmRemoval(item)
                        refresh()
                    } catch { removalFailed(error) }
                }
                Button(tr("取消", "Cancel"), role: .cancel) {}
            } message: { _ in
                Text(tr("只移除签名库中的这份副本。本次已选的笔迹和已签署的 PDF 都会保留。",
                        "Only this saved copy will be removed. Your current selection and signed PDFs will be kept."))
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.png]) { result in
                switch result {
                case .success(let file): session.importSignature(file, into: $step.ink)
                case .failure(let failure):
                    if !(failure is CancellationError) { error = failure.localizedDescription }
                }
            }.problem($error)
    }
}

struct CropControls: View {
    @Binding var step: DocumentStep

    var body: some View {
        Section {
            Toggle(
                tr("四边等距", "Equal margins"),
                isOn: Binding(
                    get: { step.crop == nil },
                    set: { equal in
                        if equal { step.margin = step.crop?.top ?? step.margin }
                        step.crop = equal ? nil : DocumentCrop(all: step.margin)
                    }))
            if let crop = Binding($step.crop) {
                control(tr("上", "Top"), crop.top)
                control(tr("下", "Bottom"), crop.bottom)
                control(tr("左", "Left"), crop.left)
                control(tr("右", "Right"), crop.right)
            } else {
                control(tr("页边", "Margins"), $step.margin)
            }
        } footer: {
            Text(tr("按阅读方向裁剪。仅隐藏页外内容，不能用于涂销。", "Crops as displayed. Hidden content is not redacted."))
        }
    }

    func control(_ name: String, _ amount: Binding<Double>) -> some View {
        VStack {
            LabeledContent(name, value: amount.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
            Slider(value: amount, in: 0...0.4, step: 0.01).accessibilityLabel(name)
        }
    }
}

struct ExtraOptions: View {
    @Binding var step: DocumentStep
    var files: [URL] = []
    var session: DocumentSession? = nil
    var body: some View {
        let tool = step.tool
        if tool == .uniformPaper, session != nil, files.count == 1, let source = files.first, source.isPDF {
            Section {
                PrintAction(url: source, label: tr("直接打印当前 PDF", "Print Current PDF"))
            } footer: {
                Text(tr("下方纸张设置只用于生成新副本。", "Paper settings below apply only to a new copy."))
            }
        }
        if DocumentTool.pageLayoutTools.contains(tool) {
            PrintLayoutOptions(tool: tool, layout: $step.layout)
        }
        if tool == .rename {
            Section {
                LabeledContent(tr("起始序号", "Start numbering at")) {
                    TextField("1", value: $step.sequenceStart, format: .number.grouping(.never))
                        .multilineTextAlignment(.trailing).keyboardType(.numberPad)
                        .accessibilityIdentifier("rename-start")
                }
            } footer: {
                Text(tr("仅批量命名时编号，可从 1 至 999999 开始。", "Numbering applies to batches. Choose 1 to 999999."))
            }
        }
        if tool == .long {
            LongImageOption(enabled: Binding(get: { step.splitLong ?? false }, set: { step.splitLong = $0 }))
        }
        if tool == .slides {
            Section {
                Picker(tr("幻灯片比例", "Slide size"), selection: Binding(
                    get: { step.slideAspect ?? .firstPage }, set: { step.slideAspect = $0 }
                )) {
                    Text(tr("跟随首页", "Match first page")).tag(PagePresentation.Aspect.firstPage)
                    Text(tr("宽屏 16:9", "Widescreen 16:9")).tag(PagePresentation.Aspect.wide)
                    Text(tr("标准 4:3", "Standard 4:3")).tag(PagePresentation.Aspect.standard)
                }
                .accessibilityIdentifier("slides-aspect")
            } footer: {
                Text(tr("每份 PDF 生成一个 PPTX。每页按原比例放入一张幻灯片，可调序、加批注，页内文字不可单独编辑。",
                        "One PPTX per PDF. Each slide contains a full-page image. You can reorder slides and add notes. Page text stays in the image."))
            }
        }
        if tool == .barcodes {
            Text(tr("可复制结果、保存文字或导出 Excel 清单。不会自动打开链接。",
                    "Copy a result, save text or export an Excel list. Links stay closed."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        if tool == .compose || tool == .filter {
            Picker(tr("滤镜", "Filter"), selection: $step.style) {
                ForEach(ScanStyle.allCases, id: \.self) { style in Text(style.label).tag(style) }
            }
            Toggle(tr("自动校正纸张边缘", "Correct document perspective"), isOn: $step.correctPerspective)
                .accessibilityIdentifier("scan-correct")
            if step.correctPerspective {
                Text(tr("适用于单张纸的照片。相机扫描件通常已校正，保存前请核对四角。",
                        "For photos of one sheet. Camera scans are usually already corrected. Check the corners before saving."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if tool == .word {
            Section {
                Picker(tr("内容", "Content"), selection: Binding(get: { step.wordMode ?? .text },
                                                               set: { step.wordMode = $0 })) {
                    ForEach(WordMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }.accessibilityIdentifier("word-mode")
                if (step.wordMode ?? .text) == .mixed {
                    Toggle(tr("严格防隐字校验", "Strict visibility check"), isOn: $step.strictWordVisibility)
                        .accessibilityIdentifier("word-strict-visibility")
                }
            } footer: {
                switch step.wordMode ?? .text {
                case .mixed:
                    if step.strictWordVisibility {
                        Text(tr("启用逐像素防隐字校验，仅在完全确认无遮挡、无裁切异常时导出可编辑文字，否则整页按图片保留。",
                                "Verify every glyph pixel against clips and paint before keeping text; uncertain pages stay images."))
                    } else {
                        Text(tr("直接重建可编辑文字、表格与图形，兼容绝大多数中/日/英 PDF；扫描页按图片保留，可改用「整页识字」。",
                                "Rebuild editable text, tables and artwork directly for CJK and multilingual PDFs; use OCR all pages for scans."))
                    }
                case .layout:
                    Text(tr("按页嵌入图片，文字不可单独编辑。遇到遮挡批注或表单时停止。",
                            "Embed page images without editable text. Covering annotations or forms stop conversion."))
                case .text:
                    Text(tr("只导出文字，扫描页自动识字。不含图片和原版式。",
                            "Export text with local OCR for scans. Images and formatting are omitted."))
                case .ocr:
                    Text(tr("逐页重新识别文字，不保留图片。请核对数字和字序。",
                            "Recognize text on every page without images. Check numbers and reading order."))
                }
            }
        }
        if tool == .pages {
            TextField(tr("选页，如 1,3-5（可选）", "Pages, e.g. 1,3-5 (optional)"), text: $step.range)
        }
        if tool == .crop { CropControls(step: $step) }
        if tool == .cards {
            Section(tr("正面在前 · 已裁边", "Cropped photos · Front first")) {
                Toggle(tr("旋转 180°", "Rotate 180°"), isOn: $step.horizontal)
                Text("A4  ·  85.60 × 53.98 mm × \(step.mark.scale.formatted())").font(.footnote)
            }
        }
        if tool == .sign { SignOptions(step: $step, session: session) }
        if tool == .sign || tool == .cards {
            Section(tr("位置与大小", "Placement")) {
                HStack {
                    Text(tr("水平", "X"))
                    Slider(value: $step.mark.x, in: 0...1)
                }
                HStack {
                    Text(tr("垂直", "Y"))
                    Slider(value: $step.mark.y, in: 0...1)
                }
                HStack {
                    Text(tr("比例", "Scale"))
                    Slider(value: $step.mark.scale, in: 0.4...1.6, step: 0.05)
                }
            }
        }
        if tool == .redact { RedactionOptions(step: $step, files: files) }
        if tool == .watermark || tool == .cards {
            Section {
                TextField(tr("仅供…使用", "For … only"), text: $step.text)
                    .accessibilityIdentifier("pdf-watermark-text")
                if !step.text.isEmpty {
                    if tool == .watermark {
                        Picker(tr("位置", "Placement"), selection: $step.mark.placement) {
                            Text(tr("斜向平铺", "Tiled")).tag(PDFWatermark.Placement.tile)
                            Text(tr("页眉", "Header")).tag(PDFWatermark.Placement.header)
                            Text(tr("页脚", "Footer")).tag(PDFWatermark.Placement.footer)
                        }
                        .accessibilityIdentifier("pdf-watermark-placement")
                    }
                    if step.mark.placement == .tile || tool == .cards {
                        Stepper(tr("密度", "Density") + " \(step.mark.density)", value: $step.mark.density, in: 1...6)
                        HStack {
                            Text(tr("角度", "Angle"))
                            Slider(value: $step.mark.angle, in: -90...90)
                        }
                    }
                    if tool == .watermark {
                        HStack {
                            Text(tr("字号", "Size"))
                            Slider(value: $step.mark.fontSize, in: 0...48, step: 1)
                            Text(step.mark.fontSize == 0 ? tr("自动", "Auto") : "\(Int(step.mark.fontSize))")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Text(tr("透明度", "Opacity"))
                        Slider(value: $step.mark.opacity, in: 0.05...0.8)
                    }
                    Picker(tr("颜色", "Color"), selection: $step.mark.color) {
                        Text(tr("灰", "Gray")).tag(0)
                        Text(tr("蓝", "Blue")).tag(1)
                        Text(tr("红", "Red")).tag(2)
                    }
                    if tool == .watermark {
                        WatermarkPreview(text: step.text, mark: step.mark)
                            .frame(height: 168)
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                            .accessibilityIdentifier("pdf-watermark-preview")
                    }
                }
            } header: {
                Text(tool == .watermark ? tr("防盗水印", "Anti-copy watermark") : tr("用途水印", "Purpose watermark"))
            } footer: {
                Text(
                    tr("仅作可视标记。导出保留原页文字和图片，原文件不变。",
                       "Visual marks only. Export keeps the original text and images. The source file is unchanged.")
                )
            }
        }
    }
}

/// Live layout of the mark on a blank page. Export still draws on the PDF itself.
private struct WatermarkPreview: View {
    let text: String
    let mark: Mark

    var body: some View {
        GeometryReader { geo in
            let page = CGSize(width: geo.size.width, height: geo.size.height)
            let size = PDFWatermark.fontSize(page: page, density: mark.density, requested: mark.fontSize)
            let ink = [Color.secondary, Color.blue, Color.red][min(2, max(0, mark.color))]
                .opacity(mark.opacity)
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.white)
                if mark.placement == .tile {
                    let cell = min(page.width, page.height) / CGFloat(max(1, mark.density))
                    ForEach(0..<(mark.density * mark.density), id: \.self) { index in
                        let row = index / mark.density
                        let col = index % mark.density
                        Text(text)
                            .font(.system(size: max(8, size), weight: .medium))
                            .foregroundStyle(ink)
                            .rotationEffect(.degrees(mark.angle))
                            .position(x: cell * (CGFloat(col) + 0.5), y: cell * (CGFloat(row) + 0.5))
                    }
                } else {
                    let band = PDFWatermark.band(page: page, placement: mark.placement, fontSize: size)
                    Text(text)
                        .font(.system(size: max(8, size), weight: .medium))
                        .foregroundStyle(ink)
                        .position(x: band.midX, y: band.midY)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08)))
        }
    }
}

struct LongImageOption: View {
    @Binding var enabled: Bool
    var body: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("过长时自动分段", "Split long images when needed"))
                Text(tr("每张宽 1200、高最多 20000 像素。只在页与页之间分段。",
                        "Each image is 1200 px wide and up to 20000 px tall. Splits occur between pages only."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("pdf-long-split")
    }
}
