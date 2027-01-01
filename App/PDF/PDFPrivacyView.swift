import PDFKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Read privacy fields from one local PDF, then export a cleaned copy.
struct PDFPrivacyView: View {
    @StateObject private var job: PDFToolSession
    @State private var removeAnnotations = false
    @State private var cleaned: PDFToolFile?
    @State private var preview: URL?
    @State private var report: PDFPrivacyAudit.Report?
    @State private var summary: PDFPrivacyAudit.ScrubSummary?

    init(input: PDFToolFile? = nil) {
        _job = StateObject(wrappedValue: PDFToolSession(input: input))
    }

    private var original: PDFToolFile? {
        guard let input = job.first, !input.isSelection else { return nil }
        return input
    }

    var body: some View {
        List {
            Section {
                PDFToolInput(job: job, identifier: "pdf-privacy-pick")
                if job.first?.isSelection == true {
                    Text(tr("已整理的页面无法代表完整原件，请选择原始 PDF。",
                            "Organized pages cannot represent the full original. Choose the source PDF."))
                        .foregroundStyle(.secondary)
                }
                Toggle("同时移除批注、链接和表单", isOn: $removeAnnotations)
                    .disabled(job.busy)
                    .onChange(of: removeAnnotations) { _, _ in
                        cleaned = nil
                        summary = nil
                    }
                    .frame(minHeight: 44)
                Button(job.busy ? "正在处理…" : "开始体检") { inspect() }
                    .toolboxProminent()
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .disabled(original == nil || job.busy)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("pdf-privacy-run")
            } footer: {
                Text(removeAnnotations
                     ? "仅移除无外观的链接和空白处的墨迹、文本框表单。批注可能挡住内容时会停止。导出后请逐页核对副本。"
                     : "本机检查文档与页面属性、批注、链接、表单和附件结构。请另行核对正文和图片。只导出副本。")
            }
            if let report, original != nil {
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
                    Button(removeAnnotations ? "清除元数据与批注" : "清除元数据") { scrub() }
                        .disabled(job.busy)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("pdf-privacy-scrub")
                    Menu("导出体检报告") {
                        Button("仅导出检查结果") {
                            job.exportReport({ report.markdown(includingValues: false) }, named: "PDF隐私体检.md")
                        }
                        Button("包含作者、标题等原值") {
                            job.exportReport({ report.markdown }, named: "PDF隐私体检详情.md")
                        }
                    }
                    .disabled(job.busy)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("pdf-privacy-export")
                }
            }
            if let summary, original != nil {
                Section("清除结果") {
                    if let cleaned {
                        Button("预览已清理的副本") { if original != nil { preview = cleaned.url } }
                            .accessibilityIdentifier("pdf-privacy-preview")
                        Button("分享已清理的副本") { if original != nil { job.share = cleaned } }
                    }
                    ForEach(summary.after.findings.filter(\.exposed)) { finding in
                        Text(finding.title + " · " + finding.detail)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text(summary.confirmation)
                        .accessibilityIdentifier("pdf-privacy-result")
                    Text("清除后仍暴露 \(summary.after.exposedCount) 项，风险\(summary.after.risk.label)。")
                        .foregroundStyle(.secondary)
                }
            }
            if let issue = job.issue {
                Text(issue).foregroundStyle(Color.toolboxDanger)
            }
        }
        .navigationTitle("PDF 隐私体检")
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($preview)
        .pdfToolSession(job) { report = nil; summary = nil; cleaned = nil }
    }

    private func color(_ risk: PDFPrivacyAudit.Risk) -> Color {
        switch risk {
        case .low: return .toolboxSuccess
        case .medium: return .toolboxWarning
        case .high: return .toolboxDanger
        }
    }

    private func inspect() {
        guard let source = original else { return }
        cleaned = nil
        summary = nil
        job.run({ PDFPrivacyAudit.audit(try PDFPrivacyFile.snapshot(at: source.url)) }) { report = $0 }
    }

    private func scrub() {
        guard let source = original else { return }
        let drop = removeAnnotations
        cleaned = nil
        summary = nil
        job.run({
            let file = try PDFToolFile.write("PDF隐私清除.pdf", pages: source.pages) { output in
                _ = try PDFPrivacyFile.scrub(source.url, removeAnnotations: drop, to: output)
            }
            return (file, try PDFPrivacyFile.snapshot(at: file.url))
        }) { result in
            let after = PDFPrivacyAudit.audit(result.1)
            if let report {
                let cleared = report.findings.filter { old in
                    old.exposed && after.findings.contains { $0.kind == old.kind && !$0.exposed }
                }.count
                summary = PDFPrivacyAudit.ScrubSummary(before: report, after: after, clearedCount: cleared)
            }
            cleaned = result.0
        }
    }
}

enum PDFPrivacyFile {
    static func snapshot(at url: URL) throws -> PDFPrivacyAudit.Snapshot {
        let document = try PDFProcessor.openForCopying(url)
        return try snapshot(document)
    }

    static func snapshot(_ document: PDFDocument) throws -> PDFPrivacyAudit.Snapshot {
        guard let root = document.page(at: 0)?.pageRef?.document?.catalog else { throw DocumentIssue.invalid }
        func has(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Bool {
            var object: CGPDFObjectRef?
            return CGPDFDictionaryGetObject(dictionary, key, &object)
        }
        // Metadata streams are distinct from PDFKit's standard Info fields.
        // Check for their presence without decoding XML or following any links.
        var metadata = has(root, "Metadata") ? 1 : 0
        var attachments = has(root, "AF") || has(root, "Collection")
        var names: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(root, "Names", &names), let names {
            attachments = attachments || has(names, "EmbeddedFiles")
        }
        var fields: CGPDFArrayRef?
        var form: CGPDFDictionaryRef?
        var topLevelFields = 0
        if CGPDFDictionaryGetDictionary(root, "AcroForm", &form), let form {
            if CGPDFDictionaryGetArray(form, "Fields", &fields), let fields {
                topLevelFields = CGPDFArrayGetCount(fields)
            }
            if has(form, "XFA") { topLevelFields = max(1, topLevelFields) }
        }
        let attributes = document.documentAttributes ?? [:]
        var annotations = 0, links = 0, forms = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index), let dictionary = page.pageRef?.dictionary else {
                throw PDFProcessor.Failure.missingPage(index + 1)
            }
            if has(dictionary, "Metadata") { metadata += 1 }
            attachments = attachments || has(dictionary, "AF")
            for annotation in page.annotations {
                switch (annotation.type ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() {
                case "link": links += 1
                case "widget": forms += 1
                case "fileattachment": attachments = true; annotations += 1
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
            formFieldCount: max(forms, topLevelFields),
            extendedMetadataCount: metadata,
            hasAttachments: attachments
        )
    }

    static func scrub(_ url: URL, removeAnnotations: Bool, to output: URL) throws -> PDFPrivacyAudit.ScrubSummary {
        guard !FileManager.default.fileExists(atPath: output.path) else { throw DocumentIssue.write }
        let document = try PDFProcessor.openForEditing(url)
        let before = try snapshot(document)
        guard !before.hasAttachments else {
            throw DocumentIssue("检测到附件结构，无法验证附件隐私。请先另存一份不含附件的 PDF。",
                                "Attachments cannot be verified. First save a copy without attachments.")
        }
        var complete = false
        defer { if !complete { DocumentDisk.clean(output) } }
        let replayMetadata = before.extendedMetadataCount > 0 && before.linkCount == 0
            && before.annotationCount == 0 && before.formFieldCount == 0
        if removeAnnotations || replayMetadata {
            // Removing page widgets alone can leave their values in the
            // document catalog. Replay visible page content into a fresh PDF.
            try PDFOverlay.write(url, to: output, strippingAnnotations: removeAnnotations) { _, _, _, _ in }
            guard let pdf = CGPDFDocument(output as CFURL), let root = pdf.catalog else { throw DocumentIssue.write }
            var forms: CGPDFDictionaryRef?
            guard !CGPDFDictionaryGetDictionary(root, "AcroForm", &forms) else { throw DocumentIssue.write }
        } else {
            for index in 0..<document.pageCount {
                try Task.checkCancellation()
                guard let page = document.page(at: index),
                      PDFTextVisibility.hasStableAppearance(page, keepingForm: true) else {
                    throw PDFProcessor.Failure.covered(index + 1)
                }
            }
            document.documentAttributes = [:]
            guard document.write(to: output) else { throw DocumentIssue.write }
        }
        try DocumentDisk.verify(output, pages: document.pageCount)
        let after = try snapshot(at: output)
        guard !after.hasAttachments, after.extendedMetadataCount == 0 else {
            throw DocumentIssue("副本仍有扩展元数据或附件结构，已停止导出。",
                                "Extended metadata or attachments remain. Export stopped.")
        }
        guard after.author.isEmpty, after.title.isEmpty, after.subject.isEmpty, after.keywords.isEmpty,
              after.annotationCount == (removeAnnotations ? 0 : before.annotationCount),
              after.formFieldCount == (removeAnnotations ? 0 : before.formFieldCount),
              after.linkCount == (removeAnnotations ? 0 : before.linkCount) else {
            throw DocumentIssue("清除结果未通过核验，已停止导出。", "Could not verify the cleaned copy.")
        }
        complete = true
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
