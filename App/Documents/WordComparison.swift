import QuickLook
import SwiftUI

/// The initial view must be the generated file. Never use the source PDF as
/// a substitute preview when the provider cannot display a Word document.
struct WordComparison: View {
    let source: URL
    let output: URL
    @Binding var quick: URL?
    let mixed: Bool
    @State private var original = false
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 6) {
            GlassTabs(tr("核对文件", "Compare files"), selection: $original, options: [false, true],
                      title: { $0 ? tr("原 PDF", "Original PDF") : tr("Word 结果", "Word result") },
                      identifier: { $0 ? "word-source" : "word-result" })
                .zIndex(1)
            if original {
                ResultPDFView(url: source).accessibilityIdentifier("word-original-preview")
                    .clipped()
            } else if mixed {
                WordFilePreview(url: output, mixed: true).id(output)
                    .accessibilityIdentifier("word-file-preview")
            } else {
                WordSystemPreview(url: output).id(output)
                    .accessibilityIdentifier("word-file-preview")
            }
            let file = original ? source : output
            Button {
                if !original && mixed { expanded = true } else { quick = file }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                    Text(verbatim: file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }
            .disabled((original || !mixed) && !QLPreviewController.canPreview(file as NSURL))
            .accessibilityHint(tr("全屏预览", "Open full screen"))
            .accessibilityIdentifier(original ? "word-open-source" : "word-open-export")
        }
        .padding(.horizontal)
        .sheet(isPresented: $expanded) { WordFullscreen(url: output, mixed: true) }
    }
}

struct WordSheet: Identifiable {
    let url: URL
    var id: URL { url }
}

struct WordFullscreen: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    var mixed = false

    var body: some View {
        NavigationStack {
            WordFilePreview(url: url, mixed: mixed).id(url)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("完成", "Done")) { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) { ShareLink(item: url) }
                }
        }
    }
}

private struct WordFilePreview: View {
    let url: URL
    let mixed: Bool
    @State private var proof: WordProofRender?
    @State private var fallback = false

    var body: some View {
        VStack(spacing: 4) {
            if let proof {
                ResultPDFView(url: proof.url).id(proof.url)
                Text(tr("按 DOCX 版面预览，字体与分页以 Word 为准。", "DOCX preview. Fonts and breaks can vary in Word."))
                    .font(.caption).foregroundStyle(.secondary)
            } else if fallback {
                if mixed {
                    Text(tr("系统预览可能移动图表，请用 Word 核对。", "System preview can shift artwork. Check in Word."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                WordSystemPreview(url: url)
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: url) {
            guard proof == nil, !fallback else { return }
            let file = url
            let task = Task.detached(priority: .userInitiated) { try WordProofRender(file) }
            let result = await withTaskCancellationHandler {
                try? await task.value
            } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            proof = result
            fallback = result == nil
        }
    }
}

private struct WordSystemPreview: View {
    let url: URL
    var body: some View {
        if QLPreviewController.canPreview(url as NSURL) {
            WordQuickLook(url: url)
        } else {
            ContentUnavailableView(
                tr("无法直接预览此文件", "Preview unavailable"), systemImage: "doc.text",
                description: Text(tr("请保存副本，再用 Word 或其他兼容应用打开。",
                                     "Save a copy and open it in Word or another compatible app.")))
        }
    }
}

private struct WordQuickLook: UIViewControllerRepresentable {
    let url: URL

    @MainActor final class Source: NSObject, QLPreviewControllerDataSource {
        let file: NSURL
        init(_ url: URL) { file = url as NSURL }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { file }
    }

    func makeCoordinator() -> Source { Source(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    // SwiftUI creates a fresh preview and data source whenever the URL changes.
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}
