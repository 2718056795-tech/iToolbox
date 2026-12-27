import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Compare two local PDFs. Text stays on device. The report can be copied or shared.
struct PDFDiffView: View {
    @State private var before: URL?
    @State private var after: URL?
    @State private var picking: Side?
    @State private var ignoreWhitespace = true
    @State private var onlyChanges = true
    @State private var report: PDFDiff.Report?
    @State private var issue: String?
    @State private var busy = false
    @State private var share: URL?

    private enum Side: String, Identifiable {
        case before, after
        var id: String { rawValue }
    }

    var body: some View {
        List {
            Section {
                fileRow("原版", url: before, side: .before)
                fileRow("新版", url: after, side: .after)
                Toggle("忽略多余空白", isOn: $ignoreWhitespace)
                    .frame(minHeight: 44)
                Button(busy ? "正在对比…" : "开始对比") { compare() }
                    .toolboxProminent()
                    .disabled(before == nil || after == nil || busy)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("pdf-diff-run")
            } footer: {
                Text("只比较本机提取的文字。扫描件没有文字层时，这一页会显示为空白。")
            }
            if let report {
                Section {
                    HStack(spacing: 8) {
                        stat("新增", report.addedCount, .green)
                        stat("删除", report.removedCount, .red)
                        stat("修改", report.modifiedCount, .orange)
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
                        UIPasteboard.general.string = report.markdown
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("pdf-diff-copy")
                    Button("导出差异报告") { export(report) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("pdf-diff-export")
                }
            }
            if let issue {
                Text(issue).foregroundStyle(.red)
            }
        }
        .navigationTitle("PDF 差异对比")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                      allowedContentTypes: [.pdf]) { result in
            guard let side = picking else { return }
            picking = nil
            switch result {
            case .success(let url):
                if side == .before { before = url } else { after = url }
                report = nil
            case .failure:
                issue = "没有选到 PDF。"
            }
        }
        .sheet(isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } })) {
            if let share { MediaShare(files: [share]) }
        }
    }

    private func fileRow(_ title: String, url: URL?, side: Side) -> some View {
        Button { picking = side } label: {
            HStack {
                Text(title)
                Spacer()
                Text(url?.lastPathComponent ?? "选择 PDF")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier(side == .before ? "pdf-diff-before" : "pdf-diff-after")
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
                Text(hunk.after).foregroundStyle(.green)
            case .removed:
                Text(hunk.before).strikethrough().foregroundStyle(.red)
            case .modified:
                Text(hunk.before).strikethrough().foregroundStyle(.red)
                Text(hunk.after).foregroundStyle(.green)
            case .unchanged:
                Text(hunk.before).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func compare() {
        guard let before, let after else { return }
        busy = true
        issue = nil
        let ignore = ignoreWhitespace
        Task.detached(priority: .userInitiated) {
            let accessedBefore = before.startAccessingSecurityScopedResource()
            let accessedAfter = after.startAccessingSecurityScopedResource()
            defer {
                if accessedBefore { before.stopAccessingSecurityScopedResource() }
                if accessedAfter { after.stopAccessingSecurityScopedResource() }
            }
            do {
                let left = try Self.pages(in: before)
                let right = try Self.pages(in: after)
                let result = PDFDiff.compare(before: left, after: right, ignoreWhitespace: ignore)
                await MainActor.run {
                    report = result
                    busy = false
                }
            } catch {
                await MainActor.run {
                    issue = "无法读取这两份 PDF。"
                    busy = false
                }
            }
        }
    }

    private static func pages(in url: URL) throws -> [String] {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw DocumentIssue.invalid
        }
        return (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
    }

    private func export(_ report: PDFDiff.Report) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDF差异.md")
        do {
            try report.markdown.write(to: url, atomically: true, encoding: .utf8)
            share = url
        } catch {
            issue = "无法写出差异报告。"
        }
    }
}
