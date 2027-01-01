import SwiftUI

extension ExtractedTable {
    var reviewTitle: String {
        let label = tr(title, "Page \(page) · Table \(number)")
        return flagged.isEmpty ? label : label + " ⚠ \(flagged.count)"
    }
}

/// Evaluate the originals before removing repeated headers or combining pages.
/// A single, visible table already shows its ordinary low-confidence cells.
struct TableExportCheck {
    let target: Int?
    let message: String
    let blocked: Bool
    let only: Int?
    let save: Bool

    init?(_ tables: [ExtractedTable], only: Int? = nil, save: Bool = false, omissions: [String] = []) {
        let scope = tables.indices.filter { only == nil || $0 == only }
        let conflicts = scope.filter { !tables[$0].conflictingMerges.isEmpty }
        let readings = scope.filter { !tables[$0].readings.isEmpty }
        let marked = scope.filter { !tables[$0].flagged.isEmpty }
        guard !conflicts.isEmpty || !readings.isEmpty || !omissions.isEmpty ||
                (scope.count > 1 && !marked.isEmpty) else { return nil }
        self.only = only
        self.save = save
        target = conflicts.first ?? readings.first ?? marked.first
        blocked = !conflicts.isEmpty
        var sections = [String]()
        if blocked {
            sections.append(tr("合并范围冲突。请先对照原图，取消冲突的合并。所有单元格仍可编辑。",
                               "Conflicting spans. Check the source and unmerge the affected cells first. All values remain editable."))
        }
        if !omissions.isEmpty {
            sections.append(tr("有 \(omissions.count) 项未提取，文件只包含已识别的表格。",
                               "\(omissions.count) omissions. Only recognized tables will be included.")
                + "\n" + omissions.prefix(3).joined(separator: "\n"))
        }
        if !marked.isEmpty {
            let count = marked.reduce(0) { $0 + tables[$1].flagged.count }
            let titles = marked.prefix(5).map { tables[$0].reviewTitle }.joined(separator: "\n")
            sections.append(tr("\(marked.count) 张表共 \(count) 个单元格待核对，标记不会写入文件。",
                               "\(count) marked cells in \(marked.count) tables. Marks are not exported.")
                + "\n" + titles + (marked.count > 5 ? "\n…" : ""))
        }
        if !readings.isEmpty {
            sections.append(tr("含不一致的读数或拆分的金额，请对照原文。", "Check alternate readings or split amounts against the original."))
        }
        message = sections.joined(separator: "\n\n")
    }
}

extension View {
    func tableExportAlert(_ check: Binding<TableExportCheck?>, selection: Binding<Int>,
                          proceed: @escaping (TableExportCheck) -> Void) -> some View {
        alert(tr("请核对导出范围与内容", "Review before exporting"),
              isPresented: Binding(get: { check.wrappedValue != nil }, set: { if !$0 { check.wrappedValue = nil } }),
              presenting: check.wrappedValue) { item in
            if let target = item.target {
                Button(tr("前往核对", "Review table")) { selection.wrappedValue = target }
            }
            if !item.blocked {
                Button(item.save ? tr("按当前内容保存", "Save as shown") : tr("按当前内容导出", "Export as shown")) {
                    proceed(item)
                }
            }
            Button(tr("取消", "Cancel"), role: .cancel) {}
        } message: { item in
            Text(verbatim: item.message)
        }
    }
}

struct TableReviewNotice: View {
    let table: ExtractedTable
    let unmerge: () -> Void
    @State private var details = false

    var body: some View {
        if !table.flagged.isEmpty {
            Button { details = true } label: {
                let title = table.conflictingMerges.isEmpty
                    ? tr("核对标记的单元格", "Check marked cells")
                    : tr("处理合并范围冲突", "Review conflicting spans")
                Label(title + " · \(table.flagged.count)", systemImage: "exclamationmark.triangle")
                    .font(.footnote).frame(minHeight: 44)
            }
            .accessibilityIdentifier("table-review-notice")
            .sheet(isPresented: $details) {
                NavigationStack {
                    List {
                        if !table.conflictingMerges.isEmpty {
                            Section {
                                Text(tr("识别到不一致的合并范围。取消这些合并后，文字留在当前单元格，其他合并不变。",
                                        "These spans disagree. Unmerging keeps every value in place and preserves other spans."))
                                Button(tr("取消冲突的合并", "Unmerge conflicting cells")) {
                                    unmerge()
                                    details = false
                                }
                            }
                        }
                        Section(tr("低置信度、读数差异或金额拆分，请对照原图修改", "Check uncertain readings and split amounts against the source")) {
                            ForEach(positions, id: \.self) { cell in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(tr("第 \(cell.row + 1) 行 · 第 \(cell.column + 1) 列",
                                            "Row \(cell.row + 1) · Column \(cell.column + 1)")).font(.caption)
                                    let value = table.rows[cell.row][cell.column]
                                    Text(verbatim: value.isEmpty ? tr("空白", "Empty") : value).monospacedDigit()
                                    if let readings = table.readings[cell] {
                                        Text(tr("识别原文", "Original readings")).font(.caption).foregroundStyle(.secondary)
                                        Text(verbatim: readings.joined(separator: "\n")).monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                    .navigationTitle(table.reviewTitle).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(tr("返回表格", "Back to table")) { details = false }
                        }
                    }
                }
            }
        }
    }

    private var positions: [ExtractedTable.Position] {
        table.flagged.sorted { ($0.row, $0.column) < ($1.row, $1.column) }
    }
}
