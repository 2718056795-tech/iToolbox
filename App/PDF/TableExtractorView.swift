import SwiftUI
import PhotosUI

private enum TableOutput: String {
    case excel = "Excel"
    case csv = "CSV"

    var hint: String {
        switch self {
        case .excel: return "普通数字可计算。带前导零的编号、超过 15 位的数字和公式按文本保存。"
        case .csv: return "CSV 只保留数据。疑似公式的内容会加上单引号。"
        }
    }
}

private extension TableReader {
    func writeWorkbook(_ tables: [ExtractedTable], into directory: URL) throws -> URL {
        try ExcelWorkbook.write(tables, into: directory)
    }
}

@MainActor
private final class TableSession: ObservableObject {
    struct Export: Identifiable {
        let folder: MediaFolder
        let files: [URL]
        var id: URL { folder.url }
    }

    @Published var tables: [ExtractedTable] = []
    @Published var selection = 0
    @Published var issue: String?
    @Published var exportIssue: String?
    @Published var status = ""
    @Published var export: Export?
    @Published private(set) var isCancelling = false
    var busy: Bool { !status.isEmpty }
    private let reader = TableReader()
    private var work: Task<Void, Never>?

    func cancel() {
        guard let work, !isCancelling else { return }
        isCancelling = true
        work.cancel()
    }

    func start(pages: [(number: Int, leaf: PDFLeaf)]) {
        run("正在打开 PDF") { [self] in
            try await reader.checkCount(pages.count)
            try await recognize(pages.map { .page($0.leaf, number: $0.number) })
        }
    }

    func load(_ format: ImportFormat, copy: @escaping (URL) async throws -> [URL]) {
        run("正在读取\(format.label)") { [self] in
            let folder = try MediaFolder()
            defer { withExtendedLifetime(folder) {} }
            let files = try await copy(folder.url)
            guard files.count == 1, let file = files.first else { throw MediaFailure("请一次选择一个文件。") }
            try Task.checkCancellation()
            let sources = try await reader.inputs(for: file, format: format)
            try await recognize(sources)
        }
    }

    private func run(_ title: String, exporting: Bool = false, _ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        if !exporting { issue = nil }
        exportIssue = nil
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

    private func recognize(_ sources: [TableReader.Source]) async throws {
        var skipped: [String] = []
        var found: [ExtractedTable] = []
        for (index, source) in sources.enumerated() {
            status = "正在识别第 \(index + 1) / \(sources.count) 页"
            do {
                try Task.checkCancellation()
                let result = try await reader.read(source)
                try Task.checkCancellation()
                if result.isEmpty { skipped.append(String(source.number)) }
                found.append(contentsOf: result)
            } catch {
                if Task.isCancelled {
                    if !found.isEmpty { issue = "已停止识别，保留已完成的 \(found.count) 张表格。" }
                    break
                }
                if sources.count == 1 { throw error }
                skipped.append(String(source.number))
            }
        }
        guard !found.isEmpty else {
            try Task.checkCancellation()
            throw MediaFailure("未识别出表格。请裁去多余背景，选择文字清晰、列对齐的票据、截图或 PDF。")
        }
        tables = found
        selection = 0
        if !skipped.isEmpty && !Task.isCancelled {
            issue = "第 \(skipped.joined(separator: "、")) 页未能提取表格。"
        }
    }

    func share(_ format: TableOutput, all: Bool) {
        guard tables.indices.contains(selection) else { return }
        let items = all ? tables : [tables[selection]]
        run("正在生成 \(format.rawValue)", exporting: true) { [self] in
            let folder = try MediaFolder()
            let files: [URL]
            switch format {
            case .excel: files = [try await reader.writeWorkbook(items, into: folder.url)]
            case .csv: files = try await reader.write(items, into: folder.url)
            }
            try Task.checkCancellation()
            export = Export(folder: folder, files: files)
        }
    }
}

struct TableExtractorView: View {
    let pages: [(number: Int, leaf: PDFLeaf)]
    @StateObject private var session = TableSession()
    @State private var started = false
    @State private var format: ImportFormat = .images
    @State private var output: TableOutput = .excel
    @State private var route: ImportRoute?
    @State private var photos = false
    @State private var clear = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    init(pages: [(number: Int, leaf: PDFLeaf)] = []) { self.pages = pages }

    private var inlineExport: Bool { typeSize.isAccessibilitySize || verticalSizeClass == .compact }

    var body: some View {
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
        .tint(Color.toolboxTint)
        .toolbar {
            if pages.isEmpty && !session.tables.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新选择") { clear = true }.disabled(session.busy)
                }
            }
        }
        .confirmationDialog("清除当前表格和未导出的编辑？", isPresented: $clear, titleVisibility: .visible) {
            Button("清除并重新选择", role: .destructive) {
                session.selection = 0
                session.tables = []
                session.issue = nil
                session.exportIssue = nil
            }
            Button("取消", role: .cancel) {}
        }
        .modifier(DocumentImport(route: $route, format: format, multiple: false, issue: $session.issue, receive: receive))
        .sheet(isPresented: $photos) {
            MediaPicker(mode: .jpg) { results in
                photos = false
                guard !results.isEmpty else { return }
                session.load(.images) { try await MediaSources.photos(results, job: .jpg, in: $0) }
            }.ignoresSafeArea()
        }
        .sheet(item: $session.export) { export in MediaShare(files: export.files) }
        .onAppear {
            guard !started else { return }
            started = true
            if !pages.isEmpty { session.start(pages: pages) }
            #if DEBUG && targetEnvironment(simulator)
            if pages.isEmpty && ProcessInfo.processInfo.arguments.contains("-itb-table-fixture") {
                session.load(.pdf) { [try await TableSample.make(in: $0)] }
            }
            #endif
        }
        .onExitTool { session.cancel() }
    }

    private var inputs: some View {
        VStack(spacing: 16) {
            if typeSize.isAccessibilitySize {
                sourcePicker.pickerStyle(.menu)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            } else {
                sourcePicker.pickerStyle(.segmented)
            }
            Panel {
                Label(format == .images ? "票据与截图" : "PDF 表格", systemImage: "tablecells")
                    .font(.headline)
                Text("识别完成后可核对行列，再导出为 Excel 或 CSV。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button {
                    if format == .images { photos = true } else { route = .files }
                } label: {
                    Label(format == .images ? "从相册选择" : "选择 PDF", systemImage: format == .images ? "photo" : "folder")
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .tableAction()
                .accessibilityIdentifier("table-import")
                if format == .images {
                    Button { route = .files } label: {
                        Label("从文件选择图片", systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                Divider()
                ImportAlternatives(format: format, route: $route, receive: receive)
            }
            Text(format == .images ? "一次识别一张图片。动图只取首帧。请尽量裁去多余背景，保持文字水平。" :
                 "一次最多 \(TableReader.limit) 页。较长的文档可以在「PDF 工具」中选页后提取。")
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sourcePicker: some View {
        Picker("来源", selection: $format) {
            Text("图片").tag(ImportFormat.images)
            Text("PDF").tag(ImportFormat.pdf)
        }
    }

    private func receive(_ items: [ImportItem]) {
        guard items.count == 1 else { session.issue = "请一次选择一个文件。"; return }
        session.load(format) { try await MediaSources.documents(items, in: $0) }
    }

    private var results: some View {
        let table = session.tables[session.selection]
        return Panel {
            if session.tables.count > 1 {
                Picker("共 \(session.tables.count) 张表", selection: $session.selection) {
                    ForEach(session.tables.indices, id: \.self) { index in
                        Text(session.tables[index].title).tag(index)
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
            } else if !pages.isEmpty || format == .pdf {
                Text(table.title).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Label("\(table.rows.count) 行 × \(table.width) 列", systemImage: "tablecells")
                .font(.headline).monospacedDigit().accessibilityIdentifier("table-size")
            let explanation = table.estimated ? "已按文字位置推测行列，请核对数字和空格。" : "合并单元格的内容放在左上角。"
            Text(explanation + (typeSize.isAccessibilitySize ? "点按一项即可修改。" : "横滑查看更多列，点单元格修改。"))
                .font(.subheadline).foregroundStyle(.secondary)
            TableGrid(table: table) { row, column, text in
                session.tables[session.selection].rows[row][column] = text
            }
            .id(session.selection)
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
            Group {
                if typeSize.isAccessibilitySize {
                    outputPicker.pickerStyle(.menu)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                } else {
                    outputPicker.pickerStyle(.segmented)
                }
            }
            .accessibilityIdentifier("table-format")
            // Size the footer for either explanation so switching formats
            // doesn't move the segmented control under the user's finger.
            ZStack(alignment: .topLeading) {
                Text(TableOutput.excel.hint).hidden().accessibilityHidden(true)
                Text(TableOutput.csv.hint).hidden().accessibilityHidden(true)
                Text(output.hint)
            }
            .font(.footnote).foregroundStyle(Color.toolboxDetail)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            ResponsiveRow {
                Button { session.share(output, all: false) } label: {
                    Label(session.tables.count > 1 ? "导出当前表" : "导出 \(output.rawValue)",
                          systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .tableAction().accessibilityIdentifier("table-export")
                if session.tables.count > 1 {
                    Button(output == .excel ? "全部存入工作簿" : "导出全部 CSV") {
                        session.share(output, all: true)
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("table-export-all")
                }
            }
        }
    }

    private var outputPicker: some View {
        Picker("导出格式", selection: $output) {
            Text("Excel (.xlsx)").tag(TableOutput.excel)
            Text("CSV").tag(TableOutput.csv)
        }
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
            .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(r + 1) 行，第 \(c + 1) 列")
        .accessibilityValue(value.isEmpty ? "空白" : value)
        .accessibilityHint("编辑单元格")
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
        font(.body.weight(.semibold)).foregroundStyle(Color.black.opacity(0.85))
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .controlSize(.large).tint(Color.toolboxGlow)
    }
}
