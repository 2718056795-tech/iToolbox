import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Compare two local PDFs. Text stays on device. The report can be copied or shared.
struct PDFDiffView: View {
    @StateObject private var job: PDFToolSession
    @State private var ignoreWhitespace = true
    @State private var onlyChanges = true
    @State private var report: PDFDiff.Report?

    init(input: PDFToolFile? = nil) {
        _job = StateObject(wrappedValue: PDFToolSession(input: input))
    }

    var body: some View {
        List {
            Section {
                PDFToolInput(job: job, slot: .first, title: tr("原版", "Original"), identifier: "pdf-diff-before")
                PDFToolInput(job: job, slot: .second, title: tr("新版", "Revision"), identifier: "pdf-diff-after")
                Toggle("忽略多余空白", isOn: $ignoreWhitespace)
                    .onChange(of: ignoreWhitespace) { _, _ in report = nil }
                    .frame(minHeight: 44)
                Button(job.busy ? "正在对比…" : "开始对比") { compare() }
                    .toolboxProminent()
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .disabled(job.first == nil || job.second == nil || job.busy)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("pdf-diff-run")
            } footer: {
                Text("只比较本机提取的文字。扫描件请先转成可搜索 PDF。")
            }
            if let report, job.first != nil, job.second != nil {
                Section {
                    HStack(spacing: 8) {
                        stat("新增", report.addedCount, .toolboxSuccess)
                        stat("删除", report.removedCount, .toolboxDanger)
                        stat("修改", report.modifiedCount, .toolboxWarning)
                    }
                    .accessibilityIdentifier("pdf-diff-summary")
                    Picker("范围", selection: $onlyChanges) {
                        Text("仅看变动").tag(true)
                        Text("全部页面").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("pdf-diff-filter")
                }
                ForEach(report.pages.filter { !onlyChanges || $0.changed }, id: \.index) { page in
                    Section("第 \(page.index) 页") {
                        if page.hunks.isEmpty {
                            Text("这一页没有文字").foregroundStyle(.secondary)
                        }
                        ForEach(Array(page.hunks.enumerated()), id: \.offset) { _, hunk in
                            if hunk.kind != .unchanged || !onlyChanges {
                                hunkRow(hunk)
                            }
                        }
                    }
                }
                Section {
                    Button("复制差异报告") {
                        guard job.first != nil, job.second != nil else { return }
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: report.markdown]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("pdf-diff-copy")
                    Button("导出差异报告") { job.exportReport({ report.markdown }, named: "PDF差异.md") }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("pdf-diff-export")
                }
            }
            if let issue = job.issue {
                Text(issue).foregroundStyle(Color.toolboxDanger)
            }
        }
        .navigationTitle("PDF 差异对比")
        .navigationBarTitleDisplayMode(.inline)
        .pdfToolSession(job) { report = nil }
    }

    private func stat(_ title: String, _ count: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)").font(.headline).monospacedDigit().foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder private func hunkRow(_ hunk: PDFDiff.Hunk) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch hunk.kind {
            case .added:
                Text(hunk.after).foregroundStyle(Color.toolboxSuccess)
            case .removed:
                Text(hunk.before).strikethrough().foregroundStyle(Color.toolboxDanger)
            case .modified:
                Text(hunk.before).strikethrough().foregroundStyle(Color.toolboxDanger)
                Text(hunk.after).foregroundStyle(Color.toolboxSuccess)
            case .unchanged:
                Text(hunk.before).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func compare() {
        guard let before = job.first, let after = job.second else { return }
        let ignore = ignoreWhitespace
        report = nil
        job.run({
            let left = try Self.pages(in: before.url)
            let right = try Self.pages(in: after.url)
            let result = PDFDiff.compare(before: left, after: right, ignoreWhitespace: ignore)
            try Task.checkCancellation()
            return result
        }) { report = $0 }
    }

    nonisolated static func pages(in url: URL) throws -> [String] {
        let document = try PDFProcessor.openForCopying(url)
        guard document.pageCount <= PDFBook.limit else { throw PDFProcessor.Failure.limit }
        var remaining = 2_000_000
        var rows = 50_000
        return try (0..<document.pageCount).map { index in
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { throw PDFProcessor.Failure.missingPage(index + 1) }
            guard try PDFTextVisibility.isUncovered(page) else { throw PDFProcessor.Failure.covered(index + 1) }
            let text: String
            if try PDFTextVisibility.mayIndex(page) {
                text = page.string ?? ""
            } else {
                // Never place cropped or invisible strings from the original
                // stream in a diff, clipboard item or shared Markdown report.
                guard case .text(let visible, _) = try PDFPageText.read(page, pageNumber: index + 1) else {
                    throw PDFProcessor.Failure.recognition
                }
                text = visible
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DocumentIssue("第 \(index + 1) 页缺少文字，无法可靠对比。请先识别扫描件。",
                                    "Page \(index + 1) has no text. Run OCR first.")
            }
            remaining -= text.utf8.count
            rows -= 1 + text.utf8.filter { $0 == 10 || $0 == 13 }.count
            guard remaining >= 0 && rows >= 0 else {
                throw DocumentIssue("文字过多，请拆分后再对比。", "Too much text. Split the files first.")
            }
            return text
        }
    }
}
