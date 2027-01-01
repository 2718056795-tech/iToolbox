import SwiftUI
import PhotosUI

enum TableOutput: String, CaseIterable, Sendable {
    case excel = "Excel"
    case csv = "CSV"
    case word = "Word"

    var shortTitle: String { self == .excel ? "XLSX" : rawValue }
    var formatTitle: String { self == .excel ? "Excel (.xlsx)" : rawValue }
    var allTitle: String {
        switch self {
        case .excel: return "全部存入工作簿"
        case .csv: return "导出全部 CSV"
        case .word: return "全部存入 Word"
        }
    }

    var hint: String {
        switch self {
        case .excel: return "普通数字可计算。前导零编号、超过 15 位的数字和公式按文本保存。"
        case .word: return "导出可编辑的 Word 表格（.docx）。只保留核对后的表格，不含原页其他内容。"
        case .csv: return "CSV 只保留数据。疑似公式的内容会加上单引号。"
        }
    }
}

/// Opt in so numeric-looking part codes remain literal by default.
struct TableCalculationToggle: View {
    @Binding var enabled: Bool
    var body: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("金额、百分比和科学计数法转为数值", "Convert currency, percentages and scientific notation to numbers"))
                    .font(.subheadline)
                if enabled {
                    Text(tr("金额需有前置货币符号和两位小数。不换算币种。", "Use a leading currency symbol and two decimal places. No exchange rate conversion."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 44)
        .accessibilityHint(tr("例如 ¥1,234.50、12.5% 和 1.2E-7 可参与计算。含前导零的编号仍保留原文。",
                              "Calculate with values like $1,234.50, 12.5% and 1.2E-7. Codes with leading zeros stay as text."))
        .accessibilityIdentifier("table-calculate-rates")
    }
}

extension TableReader {
    /// Both table editors run all exports on the same serial worker as recognition.
    func export(_ tables: [ExtractedTable], as format: TableOutput, into directory: URL,
                calculateFormattedNumbers: Bool = false, preserveSpelling: Bool = false) throws -> [URL] {
        try Task.checkCancellation()
        if let invalid = tables.first(where: { !$0.conflictingMerges.isEmpty }) {
            throw DocumentIssue("\(invalid.title) 的合并范围冲突，请先核对并取消冲突的合并。",
                                "\(invalid.reviewTitle) has conflicting spans. Review and unmerge them first.")
        }
        switch format {
        case .excel:
            return [try ExcelWorkbook.write(tables, into: directory, calculateFormattedNumbers: calculateFormattedNumbers,
                                            textColumns: preserveSpelling ? Set(0..<64) : [])]
        case .csv: return try write(tables, into: directory, preserveSpelling: preserveSpelling)
        case .word:
            let output = directory.appendingPathComponent("表格.docx")
            try WordDocument.writeTables(tables, to: output)
            return [output]
        }
    }
}

@MainActor
final class TableSession: ObservableObject {
    struct Export: Identifiable {
        let folder: MediaFolder
        let files: [URL]
        var id: URL { folder.url }
    }

    struct PhotoRequest: Identifiable {
        let id = UUID()
    }

    @Published var format: ImportFormat = .images {
        didSet { if format != oldValue { invalidateImport() } }
    }
    @Published var route: ImportRoute? {
        didSet {
            // DocumentImport clears the route before delivery, including folder handoffs.
            guard let route else { return }
            importID = route.id
            photos = nil
        }
    }
    @Published var photos: PhotoRequest?
    private(set) var importID = UUID()

    @Published private(set) var tables: [ExtractedTable]
    @Published var selection = 0
    @Published private(set) var fileLabels: [String] = []
    var fileInput: Bool { !fileLabels.isEmpty }
    @Published private(set) var omissions = [String]()
    @Published var issue: String?
    @Published var exportIssue: String?
    @Published private(set) var savedFormat: TableOutput?
    @Published private(set) var status = ""
    @Published var export: Export?
    @Published private(set) var isCancelling = false
    var busy: Bool { !status.isEmpty }
    private let reader = TableReader()
    private let repository: Repository
    private var saved: [ExtractedTable]
    private var originals: MediaFolder?
    private var sources = [TableReader.Source]()

    init(tables: [ExtractedTable] = [], repository: Repository = .shared) {
        self.repository = repository
        self.tables = tables
        saved = tables
    }

    // The baseline shares unchanged rows with the grid. Confirming an OCR
    // reading or changing the export options alone doesn't change the output data.
    var hasUnsavedChanges: Bool {
        zip(tables, saved).contains { table, baseline in
            table.rows != baseline.rows || table.conflictingMerges != baseline.conflictingMerges
        }
    }

    func correct(_ position: ExtractedTable.Position, to text: String) {
        guard !busy, tables.indices.contains(selection),
              tables[selection].rows.indices.contains(position.row),
              tables[selection].rows[position.row].indices.contains(position.column) else { return }
        if tables[selection].rows[position.row][position.column] != text { clearExportFeedback() }
        tables[selection].correct(position, to: text)
    }

    func unmergeConflicts() {
        guard !busy, tables.indices.contains(selection), !tables[selection].conflictingMerges.isEmpty else { return }
        clearExportFeedback()
        tables[selection].unmergeConflicts()
    }

    func clear() {
        guard !busy else { return }
        invalidateImport()
        selection = 0
        tables = []
        saved = []
        sources = []
        omissions = []
        originals = nil
        fileLabels = []
        issue = nil
        clearExportFeedback()
    }

    func clearExportFeedback() {
        savedFormat = nil
        exportIssue = nil
    }

    func reference(at index: Int) async throws -> UIImage {
        guard sources.indices.contains(index) else { throw DocumentIssue.invalid }
        let image = try await reader.preview(sources[index])
        try Task.checkCancellation()
        return UIImage(cgImage: image)
    }
    private var work: Task<Void, Never>?

    func cancel() {
        guard let work, !isCancelling else { return }
        isCancelling = true
        work.cancel()
    }

    private func invalidateImport() {
        importID = UUID()
        route = nil
        photos = nil
    }

    func pickPhotos() {
        guard format == .images, !busy, tables.isEmpty else { return }
        invalidateImport()
        photos = PhotoRequest()
    }

    func receivePhotos(_ results: [PHPickerResult], for request: PhotoRequest) {
        guard photos?.id == request.id, format == .images else { return }
        invalidateImport()
        guard !results.isEmpty else { return }
        load(.images) { try await MediaSources.photos(results, job: .jpg, in: $0) }
    }

    private func acceptsImport(_ id: UUID?, format: ImportFormat) -> Bool {
        id == importID && format == self.format && !busy && tables.isEmpty
    }

    func documentImport() -> DocumentImport {
        let id = route?.id
        let source = format
        // Read the route live, even before SwiftUI updates the old picker host.
        func current() -> Bool { acceptsImport(id, format: source) }
        return DocumentImport(route: Binding(get: { current() ? self.route : nil }, set: { next in
            if current() { self.route = next }
        }), format: source, multiple: true, issue: Binding(get: { self.issue }, set: { reason in
            guard current() else { return }
            if reason != nil { self.invalidateImport() }
            self.issue = reason
        }), onCancel: {
            if current() { self.invalidateImport() }
        }, receive: { items in
            guard let id else { return }
            self.receive(items, for: id, format: source)
        })
    }

    func receive(_ items: [ImportItem], for id: UUID, format: ImportFormat) {
        guard acceptsImport(id, format: format) else { return }
        // A paste or drop replaces a pending picker even if the new count is invalid.
        invalidateImport()
        guard (1...TableReader.limit).contains(items.count) else { issue = "请选择 1 至 30 份文件。"; return }
        load(format, names: items.map(\.name)) { try await MediaSources.documents(items, in: $0) }
    }

    func start(pages: [(number: Int, leaf: PDFLeaf)]) {
        run("正在打开 PDF") { [self] in
            try await reader.checkCount(pages.count)
            try await recognize(pages.map { .page($0.leaf, number: $0.number) })
        }
    }

    func load(_ format: ImportFormat, names: [String] = [], copy: @escaping (URL) async throws -> [URL]) {
        run("正在读取\(format.label)") { [self] in
            let folder = try MediaFolder()
            let files = try await copy(folder.url)
            try await reader.checkCount(files.count)
            if format == .spreadsheetFiles {
                let loaded = try await reader.spreadsheetFiles(files, names: names)
                try Task.checkCancellation()
                fileLabels = loaded.labels
                tables = loaded.tables
                saved = loaded.tables
                selection = 0
                return
            }
            var inputs = [TableReader.Source]()
            for file in files {
                try Task.checkCancellation()
                inputs += try await reader.inputs(for: file, format: format)
                try await reader.checkCount(inputs.count)
            }
            try await recognize(inputs, renumber: files.count > 1)
            originals = folder
        }
    }

    private func run(_ title: String, exporting: Bool = false, _ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy, exporting || tables.isEmpty else { return }
        if !exporting {
            issue = nil
            clearExportFeedback()
        }
        status = title
        work = Task {
            defer { status = ""; isCancelling = false; work = nil }
            do {
                try Task.checkCancellation()
                try await operation()
            } catch {
                if !Task.isCancelled {
                    if exporting { exportIssue = error.localizedDescription }
                    else { issue = error.localizedDescription }
                }
            }
        }
    }

    private func recognize(_ sources: [TableReader.Source], renumber: Bool = false) async throws {
        var references = [TableReader.Source]()
        var skipped: [String] = []
        var found: [ExtractedTable] = []
        for (index, source) in sources.enumerated() {
            status = "正在识别第 \(index + 1) / \(sources.count) 页"
            let page = renumber ? index + 1 : source.number
            do {
                try Task.checkCancellation()
                let result = try await reader.recognize(source, page: page)
                try Task.checkCancellation()
                references += Array(repeating: source, count: result.tables.count)
                skipped += result.warnings
                if result.tables.isEmpty && result.omissions.isEmpty {
                    skipped.append(tr("第 \(page) 页未识别出表格", "No table detected on page \(page)"))
                }
                found += result.tables
            } catch {
                if Task.isCancelled {
                    skipped.append(tr("已停止，尚有 \(sources.count - index) 页未处理。",
                                      "Stopped with \(sources.count - index) unprocessed pages."))
                    break
                }
                if sources.count == 1 { throw error }
                skipped.append(tr("第 \(page) 页", "Page \(page)") + " · " + error.localizedDescription)
            }
        }
        guard !found.isEmpty else {
            try Task.checkCancellation()
            throw MediaFailure(skipped.joined(separator: "\n") + "\n" +
                tr("请分别裁出表格后重试，确保文字清晰、列对齐。", "Crop each table and retry with clear, aligned columns."))
        }
        self.sources = references
        tables = found
        saved = found
        selection = 0
        omissions = skipped
    }

    func share(_ format: TableOutput, all: Bool, join: Bool = false, save: Bool = false,
               calculateFormattedNumbers: Bool = false) {
        guard tables.indices.contains(selection) else { return }
        let selected = selection
        let items: [ExtractedTable]
        if all && join {
            guard let combined = ExtractedTable.joined(tables) else {
                exportIssue = tr("请核对列数、首行文字及合并范围。总行数不能超过 500。",
                                 "Check column counts, first-row text and spans. Limit 500 rows.")
                return
            }
            items = [combined]
        } else { items = all ? tables : [tables[selection]] }
        run("正在生成 \(format.rawValue)", exporting: true) { [self] in
            let folder = try MediaFolder()
            let files = try await reader.export(items, as: format, into: folder.url,
                                                calculateFormattedNumbers: calculateFormattedNumbers,
                                                preserveSpelling: fileInput)
            try Task.checkCancellation()
            if save {
                _ = try await repository.publish(files, name: nil, operation: DocumentTool.table.rawValue)
                // A share sheet (including a cancelled one) isn't a save receipt.
                if all { saved = tables } else { saved[selected] = tables[selected] }
                savedFormat = format
            } else {
                export = Export(folder: folder, files: files)
            }
            withExtendedLifetime(folder) {}
        }
    }
}

struct TableExtractorView: View {
    let pages: [(number: Int, leaf: PDFLeaf)]
    @StateObject private var session = TableSession()
    @State private var started = false
    private var format: ImportFormat { session.format }
    @State private var output: TableOutput = .excel
    @State private var clear = false
    @State private var discard = false
    @State private var join = false
    @State private var calculateFormattedNumbers = false
    @State private var exportCheck: TableExportCheck?
    @State private var showOriginal = false
    @State private var image: UIImage?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    init(pages: [(number: Int, leaf: PDFLeaf)] = []) { self.pages = pages }

    private var inlineExport: Bool { typeSize.isAccessibilitySize || verticalSizeClass == .compact }

    var body: some View {
        let protectEdits = session.hasUnsavedChanges
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    ImportNotice(message: $session.issue)
                    if session.tables.indices.contains(session.selection) {
                        results
                        if inlineExport { Panel { exportActions } }
                    } else if pages.isEmpty {
                        inputs
                    } else {
                        Panel {
                            Label("已选 \(pages.count) 页", systemImage: "doc.on.doc").font(.headline)
                            Text("保留 PDF 工作区页码。一次最多 \(TableReader.limit) 页。")
                                .font(.subheadline).foregroundStyle(.secondary)
                            if !session.busy && pages.count <= TableReader.limit {
                                Button("重新识别") { session.start(pages: pages) }.frame(minHeight: 44)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
                .id("table-workspace-start")
                .disabled(session.busy)
            }
            .onChange(of: session.tables.isEmpty) { proxy.scrollTo("table-workspace-start", anchor: .top) }
        }
        .toolboxBottomBar(visible: session.busy || (!inlineExport && !session.tables.isEmpty)) { actions }
        .background(ToolboxBackdrop())
        .navigationTitle("提取表格")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(protectEdits || (pages.isEmpty && !session.tables.isEmpty))
        .interactiveDismissDisabled(protectEdits)
        .loadedWorkspace(active: pages.isEmpty && !session.tables.isEmpty,
                         trashTitle: "清除当前表格", trashIdentifier: "table-trash",
                         backIdentifier: "table-back",
                         back: {
                             if protectEdits { discard = true }
                             else { clear = true }
                         },
                         trash: { clear = true })
        .onChange(of: output) { session.clearExportFeedback() }
        .onChange(of: calculateFormattedNumbers) { session.clearExportFeedback() }
        .onChange(of: join) { session.clearExportFeedback() }
        .onChange(of: session.selection) { session.clearExportFeedback() }
        .tint(Color.toolboxTint)
        .toolbar {
            if protectEdits && !(pages.isEmpty && !session.tables.isEmpty) {
                ToolbarItem(placement: .topBarLeading) {
                    Button { discard = true } label: {
                        Label(tr("返回", "Back"), systemImage: "chevron.backward")
                    }
                    .disabled(session.busy)
                    .accessibilityIdentifier("table-back")
                }
            }
        }
        .alert(tr("放弃未保存的表格修改？", "Discard unsaved table edits?"), isPresented: $discard) {
            Button(tr("放弃修改", "Discard edits"), role: .destructive) {
                if pages.isEmpty {
                    join = false
                    calculateFormattedNumbers = false
                    showOriginal = false
                    image = nil
                    session.clear()
                } else {
                    dismiss()
                }
            }
            Button(tr("继续核对", "Keep reviewing"), role: .cancel) {}
        } message: {
            Text(tr("修改尚未保存到「本地副本」，返回后将无法恢复。",
                    "These edits haven't been saved to Local Copies. Leaving will discard them."))
        }
        .alert("清除当前表格和未导出的编辑？", isPresented: $clear) {
            Button("清除并重新选择", role: .destructive) {
                join = false
                calculateFormattedNumbers = false
                showOriginal = false
                image = nil
                session.clear()
            }
            Button("取消", role: .cancel) {}
        }
        .modifier(session.documentImport())
        .sheet(item: $session.photos) { request in
            MediaPicker(mode: .toPDF, maximum: TableReader.limit) { results in
                session.receivePhotos(results, for: request)
            }.ignoresSafeArea()
        }
        .sheet(item: $session.export) { export in MediaShare(files: export.files, folder: export.folder) }
        .tableExportAlert($exportCheck, selection: $session.selection) { item in
            session.share(output, all: item.only == nil, join: join, save: item.save,
                          calculateFormattedNumbers: calculateFormattedNumbers)
        }
        .onAppear {
            guard !started else { return }
            started = true
            if !pages.isEmpty { session.start(pages: pages) }
            #if DEBUG && targetEnvironment(simulator)
            if pages.isEmpty && ProcessInfo.processInfo.arguments.contains("-itb-table-fixture") {
                session.load(.pdf) { [try TableSample.make(in: $0)] }
            }
            #endif
        }
        .onExitTool { session.cancel() }
    }

    private var inputs: some View {
        VStack(spacing: 16) {
            GlassTabs("来源", selection: $session.format, options: [.images, .pdf, .spreadsheetFiles], title: { $0.label })
                .accessibilityIdentifier("table-source-kind")
            Panel {
                Label(format == .spreadsheetFiles ? "转换数据表" : format == .images ? "票据与截图" : "PDF 表格",
                      systemImage: "tablecells")
                    .font(.headline)
                Text(format == .spreadsheetFiles ? "直接读取单元格。核对后可导出 Excel、CSV 或 Word 表格。"
                                           : "识别完成后可核对行列，再导出为 Excel、CSV 或 Word。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button {
                    if format == .images { session.pickPhotos() } else { session.route = .files }
                } label: {
                    Label(format == .spreadsheetFiles ? "选择 CSV、TSV 或 XLSX" : format == .images ? "从相册选择" : "选择 PDF",
                          systemImage: format == .images ? "photo" : "folder")
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .tableAction()
                .accessibilityIdentifier("table-import")
                if format == .images {
                    Button { session.route = .files } label: {
                        Label("从文件选择图片", systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                Divider()
                ImportAlternatives(format: format, route: $session.route) { [id = session.importID, format] items in
                    session.receive(items, for: id, format: format)
                }
            }
            Text(format == .spreadsheetFiles
                 ? "每表最多 500 行、64 列。仅导入普通数值与文本，排版和样式不会保留。含公式、日期、隐藏内容或合并格的表请先另存为 CSV。"
                 : format == .images ? tr("按顺序最多 30 页，多页 TIFF 逐页计数。请选择静态图片，裁去多余背景并保持文字水平。",
                                         "Up to 30 pages in order, including each TIFF page. Choose still images and crop excess background.") :
                 "一次最多 \(TableReader.limit) 页。较长的文档可以在「PDF 工具」中选页后提取。")
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var results: some View {
        let table = session.tables[session.selection]
        return Panel {
            if !session.omissions.isEmpty {
                DisclosureGroup {
                    ForEach(session.omissions.indices, id: \.self) { index in
                        Text(verbatim: session.omissions[index]).font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } label: {
                    Label(tr("有 \(session.omissions.count) 项未提取，查看原因",
                             "\(session.omissions.count) omissions. Show details"), systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                }
            }
            if session.tables.count > 1 {
                Picker("共 \(session.tables.count) 张表", selection: $session.selection) {
                    ForEach(session.tables.indices, id: \.self) { index in
                        if session.fileLabels.indices.contains(index) {
                            Text(verbatim: "\(index + 1) · " + session.fileLabels[index])
                                .privacySensitive().tag(index)
                        } else {
                            Text(session.tables[index].reviewTitle).tag(index)
                        }
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
            } else if let file = session.fileLabels.first {
                Text(verbatim: file).font(.subheadline).foregroundStyle(.secondary).privacySensitive()
            } else if !pages.isEmpty || format == .pdf || !session.omissions.isEmpty {
                Text(table.reviewTitle).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Label("\(table.rows.count) 行 × \(table.width) 列", systemImage: "tablecells")
                .font(.headline).monospacedDigit().accessibilityIdentifier("table-size")
            let explanation = session.fileInput ? "已读取原始数据，按序号导出。" : table.estimated ? "已按文字位置推测行列，请核对数字和空格。" : "合并单元格的内容放在左上角。"
            Text(explanation + (typeSize.isAccessibilitySize ? "点按一项即可修改。" : "横滑查看更多列，点单元格修改。"))
                .font(.subheadline).foregroundStyle(.secondary)
            TableReviewNotice(table: table) {
                session.unmergeConflicts()
            }
            if !session.fileInput {
                DisclosureGroup("原图对照", isExpanded: $showOriginal) {
                    Group {
                        if let image {
                            TableReferenceImage(image: image)
                        } else {
                            ProgressView()
                        }
                    }
                }
                .task(id: showOriginal ? session.selection : -1) {
                    image = nil
                    guard showOriginal else { return }
                    do { image = try await session.reference(at: session.selection) }
                    catch { if !Task.isCancelled { showOriginal = false; session.issue = error.localizedDescription } }
                }
            }
            TableGrid(table: table) { row, column, text in
                session.correct(.init(row: row, column: column), to: text)
            }
            .id(session.selection)
            if session.tables.count > 1 {
                Toggle("合并同表头，去掉重复首行", isOn: $join)
                if join && ExtractedTable.joined(session.tables) == nil {
                    Text("请核对首行、列数及合并单元格，总行数不能超过 500。").font(.footnote)
                }
            }
            if output == .excel && !session.fileInput {
                TableCalculationToggle(enabled: $calculateFormattedNumbers)
            }
            if let saved = session.savedFormat {
                Label(tr("\(saved.rawValue) 已保存到「本地副本」。", "\(saved.rawValue) saved in Local Copies."),
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.primary, .green)
                    .accessibilityIdentifier("table-saved")
            }
            Button {
                requestExport(all: true, save: true)
            } label: {
                Label(session.tables.count == 1 ? "保存到本地副本" : "全部保存到本地副本", systemImage: "folder.badge.plus")
            }.frame(minHeight: 44)
                .accessibilityIdentifier("table-save")
        }
    }

    private func requestExport(all: Bool, save: Bool = false) {
        // Clear even when review or a failed join stops the request before the worker starts.
        session.clearExportFeedback()
        if let check = TableExportCheck(session.tables, only: all ? nil : session.selection,
                                        save: save, omissions: session.omissions) {
            exportCheck = check
        } else {
            session.share(output, all: all, join: join, save: save, calculateFormattedNumbers: calculateFormattedNumbers)
        }
    }

    @ViewBuilder private var actions: some View {
        if session.busy {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(session.isCancelling ? "正在取消…" : session.status)
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("取消") { session.cancel() }.frame(minWidth: 44, minHeight: 44)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(session.isCancelling)
            }
        } else {
            exportActions
        }
    }

    private var exportActions: some View {
        VStack(spacing: 8) {
            ImportNotice(message: $session.exportIssue)
            GlassTabs("导出格式", selection: $output, options: TableOutput.allCases,
                      title: { $0.formatTitle })
                .accessibilityValue(output.formatTitle)
                .accessibilityIdentifier("table-format")
            // Size the footer for the longest explanation so switching formats
            // doesn't move the segmented control under the user's finger.
            ZStack(alignment: .topLeading) {
                Text(TableOutput.excel.hint).hidden().accessibilityHidden(true)
                Text(TableOutput.word.hint).hidden().accessibilityHidden(true)
                Text(TableOutput.csv.hint).hidden().accessibilityHidden(true)
                Text(session.fileInput && output == .excel
                     ? "按文本写入 Excel，保留编号和小数原文，不执行公式。"
                     : output.hint)
            }
            .font(.footnote).foregroundStyle(Color.toolboxDetail)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            ResponsiveRow {
                Button { requestExport(all: false) } label: {
                    Label(session.tables.count > 1 ? "导出当前表" : "导出 \(output.rawValue)",
                          systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .tableAction().accessibilityIdentifier("table-export")
                if session.tables.count > 1 {
                    Button(join ? "合并导出" : output.allTitle) {
                        requestExport(all: true)
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("table-export-all")
                }
            }
        }
    }
}

private struct TableReferenceImage: View {
    let image: UIImage
    @State private var zoom: CGFloat = 1
    var body: some View {
        GeometryReader { size in
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: size.size.width * zoom, height: size.size.height * zoom)
                    .onTapGesture(count: 2) { zoom = zoom == 1 ? 2.5 : 1 }
                    .accessibilityLabel("表格原图，双击放大")
            }
        }.frame(height: 210)
    }
}

private struct TableGrid: View {
    let table: ExtractedTable
    let save: (Int, Int, String) -> Void
    @State private var editing = false
    @State private var editingLong = false
    @State private var row = 0
    @State private var column = 0
    @State private var text = ""
    @ScaledMetric private var width: CGFloat = 124
    @Environment(\.dynamicTypeSize) private var typeSize

    private var cellTitle: String { "第 \(row + 1) 行 · 第 \(column + 1) 列" }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize { rows }
            else { grid }
        }
        .alert(cellTitle, isPresented: $editing) {
            TextField("单元格内容", text: $text)
            Button("确定") { save(row, column, text) }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $editingLong) {
            TableCellEditor(title: cellTitle, initialText: text) { save(row, column, $0) }
        }
    }

    private var grid: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: 4) {
                ForEach(table.rows.indices, id: \.self) { r in
                    HStack(spacing: 4) {
                        ForEach(table.rows[r].indices, id: \.self) { c in
                            cell(r, c)
                        }
                    }
                }
            }
        }
        .frame(height: min(360, CGFloat(table.rows.count) * max(52, width * 0.5) + 8))
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(table.rows.indices, id: \.self) { r in
                    if r > 0 { Divider() }
                    Text("第 \(r + 1) 行").font(.headline).monospacedDigit()
                        .accessibilityAddTraits(.isHeader)
                    ForEach(table.rows[r].indices, id: \.self) { c in
                        cell(r, c)
                    }
                }
            }
        }
        .frame(height: 360)
    }

    private func cell(_ r: Int, _ c: Int) -> some View {
        let value = table.rows[r][c]
        let flagged = table.flagged.contains(.init(row: r, column: c))
        return Button {
            row = r
            column = c
            text = value
            if typeSize.isAccessibilitySize || value.count > 100 || value.contains(where: \.isNewline) {
                editingLong = true
            } else {
                editing = true
            }
        } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("第 \(c + 1) 列").font(.subheadline).foregroundStyle(.secondary)
                        Text(verbatim: value.isEmpty ? "空白" : value).font(.body).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.vertical, 6)
                } else {
                    Text(verbatim: value).lineLimit(2)
                        .font(.subheadline).monospacedDigit().multilineTextAlignment(.leading)
                        .frame(width: width - 16, height: max(48, width * 0.5 - 4), alignment: .leading)
                }
            }
            .padding(.horizontal, 8)
            .background(flagged ? Color.toolboxWarning.opacity(0.08) : Color.toolboxWell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if flagged {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(Color.toolboxWarning)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(r + 1) 行，第 \(c + 1) 列")
        .accessibilityValue(value.isEmpty ? "空白" : value)
        .accessibilityHint(flagged ? "低置信度，请核对并编辑" : "编辑单元格")
        .accessibilityIdentifier("table-cell-\(r)-\(c)")
        .privacySensitive()
    }
}

private struct TableCellEditor: View {
    let title: String
    let initialText: String
    let save: (String) -> Void
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(title: String, initialText: String, save: @escaping (String) -> Void) {
        self.title = title
        self.initialText = initialText
        self.save = save
        _text = State(initialValue: initialText)
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body).scrollContentBackground(.hidden).padding(8)
                .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 16))
                .padding(16).background(ToolboxBackdrop())
                .privacySensitive().accessibilityLabel("单元格内容")
                .accessibilityIdentifier("table-cell-editor")
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("确定") { save(text); dismiss() }
                    }
                }
        }
        .tint(Color.toolboxTint)
        .interactiveDismissDisabled(text != initialText)
    }
}

private extension View {
    func tableAction() -> some View {
        font(.body.weight(.semibold))
            .toolboxProminent().buttonBorderShape(.capsule)
            .controlSize(.large)
    }
}
