import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Read privacy fields from one local PDF, then export a cleaned copy.
struct PDFPrivacyView: View {
    @State private var source: URL?
    @State private var picking = false
    @State private var removeAnnotations = true
    @State private var report: PDFPrivacyAudit.Report?
    @State private var summary: PDFPrivacyAudit.ScrubSummary?
    @State private var issue: String?
    @State private var busy = false
    @State private var share: URL?

    var body: some View {
        List {
            Section {
                Button { picking = true } label: {
                    HStack {
                        Text("PDF")
                        Spacer()
                        Text(source?.lastPathComponent ?? "选择 PDF")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("pdf-privacy-pick")
                Toggle("同时移除批注、链接和表单", isOn: $removeAnnotations)
                    .frame(minHeight: 44)
                Button(busy ? "正在处理…" : "开始体检") { inspect() }
                    .toolboxProminent()
                    .disabled(source == nil || busy)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("pdf-privacy-run")
            } footer: {
                Text("只在本机读取元数据、批注、链接和表单。导出的是副本，原文件不变。")
            }
            if let report {
                Section {
                    HStack {
                        Text("风险等级")
                        Spacer()
                        Text(report.risk.label)
                            .font(.headline)
                            .foregroundStyle(color(report.risk))
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("pdf-privacy-risk")
                    Text("暴露 \(report.exposedCount) 项")
                        .foregroundStyle(.secondary)
                }
                Section("体检清单") {
                    ForEach(report.findings) { finding in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(finding.title)
                                Spacer()
                                Text(finding.exposed ? "有" : "无")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(finding.exposed ? color(finding.risk) : .secondary)
                            }
                            Text(finding.detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                Section {
                    Button("清除元数据与批注并导出") { scrub() }
                        .disabled(busy)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("pdf-privacy-scrub")
                    Button("导出体检报告") { export(report) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("pdf-privacy-export")
                }
            }
            if let summary {
                Section("清除结果") {
                    Text(summary.confirmation)
                        .accessibilityIdentifier("pdf-privacy-result")
                    Text("清除后仍暴露 \(summary.after.exposedCount) 项，风险\(summary.after.risk.label)。")
                        .foregroundStyle(.secondary)
                }
            }
            if let issue {
                Text(issue).foregroundStyle(.red)
            }
        }
        .navigationTitle("PDF 隐私体检")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url):
                source = url
                report = nil
                summary = nil
                issue = nil
            case .failure:
                issue = "没有选到 PDF。"
            }
        }
        .sheet(isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } })) {
            if let share { MediaShare(files: [share]) }
        }
    }

    private func color(_ risk: PDFPrivacyAudit.Risk) -> Color {
        switch risk {
        case .low: return .green
        case .medium: return .orange
        case .high: return .red
        }
    }

    private func inspect() {
        guard let source else { return }
        busy = true
        issue = nil
        summary = nil
        Task.detached(priority: .userInitiated) {
            let accessed = source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            do {
                let snapshot = try PDFPrivacyFile.snapshot(at: source)
                let result = PDFPrivacyAudit.audit(snapshot)
                await MainActor.run {
                    report = result
                    busy = false
                }
            } catch {
                await MainActor.run {
                    issue = "无法读取这份 PDF。"
                    busy = false
                }
            }
        }
    }

    private func scrub() {
        guard let source else { return }
        busy = true
        issue = nil
        let dropAnnotations = removeAnnotations
        Task.detached(priority: .userInitiated) {
            let accessed = source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            do {
                let output = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PDF隐私清除.pdf")
                let result = try PDFPrivacyFile.scrub(source, removeAnnotations: dropAnnotations, to: output)
                await MainActor.run {
                    summary = result
                    report = result.after
                    share = output
                    busy = false
                }
            } catch {
                await MainActor.run {
                    issue = "无法写出清除后的 PDF。"
                    busy = false
                }
            }
        }
    }

    private func export(_ report: PDFPrivacyAudit.Report) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDF隐私体检.md")
        do {
            try report.markdown.write(to: url, atomically: true, encoding: .utf8)
            share = url
        } catch {
            issue = "无法写出体检报告。"
        }
    }
}

enum PDFPrivacyFile {
    static func snapshot(at url: URL) throws -> PDFPrivacyAudit.Snapshot {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw DocumentIssue.invalid
        }
        return snapshot(document)
    }

    static func snapshot(_ document: PDFDocument) -> PDFPrivacyAudit.Snapshot {
        let attributes = document.documentAttributes ?? [:]
        var annotations = 0, links = 0, forms = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations {
                switch annotation.type {
                case "Link": links += 1
                case "Widget": forms += 1
                default: annotations += 1
                }
            }
        }
        return PDFPrivacyAudit.Snapshot(
            author: text(attributes, PDFDocumentAttribute.authorAttribute),
            title: text(attributes, PDFDocumentAttribute.titleAttribute),
            subject: text(attributes, PDFDocumentAttribute.subjectAttribute),
            keywords: keywords(attributes),
            creator: text(attributes, PDFDocumentAttribute.creatorAttribute),
            producer: text(attributes, PDFDocumentAttribute.producerAttribute),
            created: date(attributes, PDFDocumentAttribute.creationDateAttribute),
            modified: date(attributes, PDFDocumentAttribute.modificationDateAttribute),
            annotationCount: annotations,
            linkCount: links,
            formFieldCount: forms
        )
    }

    static func scrub(_ url: URL, removeAnnotations: Bool, to output: URL) throws -> PDFPrivacyAudit.ScrubSummary {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw DocumentIssue.invalid
        }
        let before = snapshot(document)
        document.documentAttributes = [:]
        if removeAnnotations {
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                for annotation in page.annotations.reversed() {
                    page.removeAnnotation(annotation)
                }
            }
        }
        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }
        guard document.write(to: output) else { throw DocumentIssue.invalid }
        let after = try snapshot(at: output)
        return PDFPrivacyAudit.compare(before: before, after: after)
    }

    private static func text(_ attributes: [AnyHashable: Any], _ key: PDFDocumentAttribute) -> String {
        (attributes[key] as? String) ?? ""
    }

    private static func keywords(_ attributes: [AnyHashable: Any]) -> String {
        if let words = attributes[PDFDocumentAttribute.keywordsAttribute] as? [String] {
            return words.joined(separator: "、")
        }
        return text(attributes, PDFDocumentAttribute.keywordsAttribute)
    }

    private static func date(_ attributes: [AnyHashable: Any], _ key: PDFDocumentAttribute) -> String {
        guard let value = attributes[key] as? Date else { return "" }
        return ISO8601DateFormatter().string(from: value)
    }
}
