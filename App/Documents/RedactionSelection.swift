import PDFKit
import SwiftUI

/// A manual, on-device check. Do not fall back to OCR, index the document,
/// persist a match, or silently add a keyword to a saved workflow.
enum RedactionNumberReview {
    static func inspect(_ url: URL) async throws -> RedactionSuggestions {
        let document = try PDFProcessor.openForEditing(url)
        guard document.pageCount <= PDFBook.limit else { throw PDFProcessor.Failure.limit }
        var report = RedactionSuggestions()
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index), !report.truncated,
                      page.numberOfCharacters > 0, page.numberOfCharacters <= RedactionSuggestions.pageLimit,
                      try PDFTextVisibility.mayIndex(page) else {
                    try report.consider(nil, page: index + 1)
                    return
                }
                try report.consider(page.string, page: index + 1)
            }
        }
        try Task.checkCancellation()
        return report
    }
}

struct RedactionSelection: View {
    let file: URL
    @Binding var entered: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var report: RedactionSuggestions?
    @State private var checked: Set<Int> = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if let report {
                    choices(report)
                } else if let error {
                    ContentUnavailableView(tr("暂时无法查找", "Check unavailable"), systemImage: "text.magnifyingglass",
                                           description: Text(error))
                } else {
                    ProgressView(tr("正在检查可见文字", "Checking visible text"))
                }
            }
            .privacySensitive()
            .navigationTitle(tr("查找敏感号码", "Find sensitive numbers"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("加入核对", "Review")) {
                        guard let report, !checked.isEmpty,
                              let text = try? report.adding(checked, to: entered) else { return }
                        entered = text
                        dismiss()
                    }
                    .disabled(!canAdd).accessibilityIdentifier("redact-add-checked")
                }
            }
        }
        .task {
            do {
                let result = try await RedactionNumberReview.inspect(file)
                try Task.checkCancellation()
                report = result
            } catch {
                if !Task.isCancelled {
                    self.error = tr("请确认文件可编辑，或返回手动框选。",
                                    "Check that the PDF is editable or return to select an area manually.")
                }
            }
        }
        .onChange(of: phase) {
            if phase == .background { report = nil; checked.removeAll(); dismiss() }
        }
    }

    private var canAdd: Bool {
        guard let report, !checked.isEmpty else { return false }
        return (try? report.adding(checked, to: entered)) != nil
    }

    private func title(_ type: RedactionSuggestions.Kind) -> String {
        switch type {
        case .mobile: return tr("手机", "Mobile")
        case .mainlandID: return tr("身份证", "Mainland ID")
        case .card: return tr("银行卡", "Payment card")
        }
    }

    private func choices(_ report: RedactionSuggestions) -> some View {
        List {
            Section {
                Text(tr("已检查 \(report.checkedPages) 页的文字层。号码可能漏识或误判，扫描页请手动框选。",
                        "Checked text on \(report.checkedPages) pages. Matches may be missing or incorrect. Mark scans manually."))
                if !report.skipped.isEmpty {
                    DisclosureGroup(tr("未检查 \(report.skipped.count) 页", "\(report.skipped.count) pages skipped")) {
                        Text(verbatim: report.skipped.map(String.init).joined(separator: ", "))
                    }.foregroundStyle(Color.toolboxWarning)
                }
                if report.truncated {
                    Text(tr("仅列出前 \(RedactionSuggestions.limit) 个号码。请分段检查剩余内容。",
                            "Showing only \(RedactionSuggestions.limit) numbers. Check the rest separately."))
                    .foregroundStyle(Color.toolboxWarning)
                }
            }.font(.subheadline)
            Section {
                if report.items.isEmpty {
                    Text(tr("已检查的文字中未找到符合规则的号码。", "No matching numbers found in the checked text."))
                        .foregroundStyle(.secondary)
                }
                ForEach(report.items) { item in
                    Button {
                        if checked.contains(item.id) { checked.remove(item.id) } else { checked.insert(item.id) }
                    } label: {
                        HStack {
                            Image(systemName: checked.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(title(item.kind) + "  " + item.display).monospacedDigit().foregroundStyle(.primary)
                                Text(tr("首次在第 \(item.page) 页 · \(item.occurrences) 处",
                                        "First on page \(item.page) · \(item.occurrences) matches"))
                                .font(.footnote).foregroundStyle(.secondary)
                            }
                        }.frame(minHeight: 44)
                    }
                    .accessibilityAddTraits(checked.contains(item.id) ? .isSelected : [])
                    .accessibilityIdentifier("redact-match-\(item.id)")
                }
            } footer: {
                if !checked.isEmpty && !canAdd {
                    Text(tr("请先缩短已有关键词，或减少选择。合计最多 \(PDFRedaction.phrasesLimit) 条。",
                            "Shorten the existing phrases or select fewer. Up to \(PDFRedaction.phrasesLimit) total."))
                        .foregroundStyle(Color.toolboxDanger)
                } else {
                    Text(tr("仅检查中国大陆手机号、居民身份证号和部分银行卡号。所选原文会显示在关键词框，请逐页核对后再导出。",
                            "Checks mainland China mobile and ID numbers and some payment cards. The selected text will appear in the keyword field. Check each page before exporting."))
                }
            }
        }
    }
}
