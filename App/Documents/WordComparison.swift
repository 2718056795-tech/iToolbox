import QuickLook
import SwiftUI

/// The initial view must be the generated file. Never use the source PDF as
/// a substitute preview when the provider cannot display a Word document.
struct WordComparison: View {
    let source: URL
    let output: URL
    @Binding var quick: URL?
    @State private var original = false

    var body: some View {
        VStack(spacing: 6) {
            GlassTabs(tr("核对文件", "Compare files"), selection: $original, options: [false, true],
                      title: { $0 ? tr("原 PDF", "Original PDF") : tr("Word 结果", "Word result") },
                      identifier: { $0 ? "word-source" : "word-result" })
            if original {
                ResultPDFView(url: source).accessibilityIdentifier("word-original-preview")
            } else if QLPreviewController.canPreview(output as NSURL) {
                WordQuickLook(url: output).id(output)
                    .accessibilityIdentifier("word-file-preview")
            } else {
                ContentUnavailableView(
                    tr("无法直接预览此文件", "Preview unavailable"), systemImage: "doc.text",
                    description: Text(tr("请保存副本，再用 Word 或其他兼容应用打开。",
                                         "Save a copy and open it in Word or another compatible app.")))
            }
            let file = original ? source : output
            Button { quick = file } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                    Text(verbatim: file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }
            .disabled(!QLPreviewController.canPreview(file as NSURL))
            .accessibilityHint(tr("全屏预览", "Open full screen"))
            .accessibilityIdentifier(original ? "word-open-source" : "word-open-export")
        }
        .padding(.horizontal)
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
