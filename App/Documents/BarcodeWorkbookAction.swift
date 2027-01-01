import SwiftUI

/// This sheet owns its own export. Dismissing it does not replace the TXT
/// report, mark captures as saved or start another camera session.
struct BarcodeWorkbookAction: View {
    let report: BarcodeReport
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack {
                Label(tr("导出 Excel 清单", "Export Excel list"), systemImage: "tablecells")
                Spacer()
                Text(tr("\(report.count) 个码", "\(report.count) codes"))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("codes-excel")
        .sheet(isPresented: $showing) { AnyView(BarcodeWorkbookSheet(report: report)) }
    }
}

private struct BarcodeWorkbookSheet: View {
    let report: BarcodeReport
    @Environment(DocumentLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var session = DocumentSession()

    var body: some View {
        NavigationStack {
            Group {
                if let product = session.preview {
                    ResultPreview(product: product, commit: { name in
                        let record = try await session.publish(product.files, captures: [], name: name,
                                                               operation: DocumentTool.barcodes.rawValue)
                        await library.reload()
                        return record
                    }, name: tr("扫码清单", "Scanned codes"), saving: $session.saving)
                } else if let failure = session.failure {
                    ContentUnavailableView {
                        Label(tr("未能生成清单", "Could not create the list"), systemImage: "tablecells")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button(tr("重试", "Try Again"), action: build)
                    }
                } else {
                    ProgressView(tr("正在生成清单", "Creating workbook"))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.work == nil ? tr("关闭", "Close") : tr("取消", "Cancel")) {
                        session.cancel()
                        dismiss()
                    }.disabled(session.saving)
                    .accessibilityIdentifier("codes-excel-close")
                }
            }
        }
        .interactiveDismissDisabled(session.saving)
        .task { if session.preview == nil && session.failure == nil { build() } }
        .onDisappear { if session.work != nil { session.cancel() } }
    }

    private func build() {
        session.start { folder, progress in
            try await Self.output(report, in: folder, progress: progress)
        } commit: { session.preview = $0 }
    }

    nonisolated private static func output(_ report: BarcodeReport, in folder: URL,
                                           progress: Progress) async throws -> DocumentProduct {
        try PDFProcessor.check(progress)
        let document = try CodeWorkbook.write(report, into: folder,
                                               chinese: Locale.preferredLanguages.first?.hasPrefix("zh") == true)
        try PDFProcessor.check(progress)
        let final = try DocumentDisk.available(folder, tr("扫码清单", "Scanned codes"), "xlsx")
        try FileManager.default.moveItem(at: document, to: final)
        try DocumentDisk.verify(final)
        return DocumentProduct(files: [final])
    }
}
