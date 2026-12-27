import SwiftUI

// The app target owns these actions. A guest inside LiveContainer can't
// register its own actions with the host's Shortcuts installation.
#if STANDALONE || targetEnvironment(simulator)
import AppIntents
import UniformTypeIdentifiers

// Shortcuts indexes these literal labels at build time. Use both languages
// here, and tr for the runtime UI. supportedContentTypes requires iOS 18.
struct MergePDFsIntent: AppIntent {
    static let title: LocalizedStringResource = "合并 PDF · Merge PDFs"
    static let description: IntentDescription? = IntentDescription(
        "按顺序合并 2–10 个 PDF，最多 100 页、32 MiB。Merge 2–10 PDFs in order, up to 100 pages and 32 MiB.",
        categoryName: "PDF", searchKeywords: ["拼接", "combine"], resultValueName: "合并的 PDF · Merged PDF")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "PDF 文件 · PDF Files", supportedTypeIdentifiers: ["com.adobe.pdf"],
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var files: [IntentFile]

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let result = try await DocumentIntentWorker.shared.run(.merge, files: files)
        return .result(value: result)
    }
}

struct ExtractPDFTextIntent: AppIntent {
    static let title: LocalizedStringResource = "提取 PDF 文字 · Extract PDF Text"
    static let description: IntentDescription? = IntentDescription(
        "单个 PDF，最多 10 页、32 MiB。无文字层时使用本机 OCR，返回不超过 2 MiB 的 TXT。One PDF, up to 10 pages and 32 MiB. Uses on-device OCR when needed. Returns TXT up to 2 MiB.",
        categoryName: "PDF", searchKeywords: ["识别", "OCR"], resultValueName: "提取的文本 · Extracted TXT")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "PDF 文件 · PDF File", supportedTypeIdentifiers: ["com.adobe.pdf"],
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var file: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let result = try await DocumentIntentWorker.shared.run(.text, files: [file])
        return .result(value: result)
    }
}

struct ImagesToPDFIntent: AppIntent {
    static let title: LocalizedStringResource = "图片转 PDF · Images to PDF"
    static let description: IntentDescription? = IntentDescription(
        "将静态图片或多页 TIFF 按顺序转为 A4 PDF，合计最多 10 页、32 MiB。Convert stills or multipage TIFFs in order to an A4 PDF. Up to 10 pages and 32 MiB total.",
        categoryName: "PDF", searchKeywords: ["照片", "photos"], resultValueName: "图片 PDF · Image PDF")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "图片 · Images", supportedTypeIdentifiers: ["public.image"],
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var images: [IntentFile]

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let result = try await DocumentIntentWorker.shared.run(.images, files: images)
        return .result(value: result)
    }
}
#endif

struct DocumentIntentsHelp: View {
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                #if STANDALONE || targetEnvironment(simulator)
                Text(tr("在「快捷指令」中搜索 iToolbox，把「选择文件」或「选择照片」的结果传给以下操作，再接「快速查看」或「存储文件」。",
                        "In Shortcuts, search for iToolbox. Pass Select File or Select Photos to one of these actions, then add Quick Look or Save File."))
                Label(tr("合并 PDF，按传入顺序处理 2–10 个文件，合计最多 100 页。",
                         "Merge PDFs in input order. Choose 2–10 files, up to 100 pages total."), systemImage: "doc.on.doc")
                Label(tr("提取 PDF 文字，单个文件最多 10 页，返回 UTF-8 文本。扫描页使用本机识别，请核对结果。",
                         "Extract PDF Text from one file of up to 10 pages. Check OCR on scans. Returns UTF-8 text."), systemImage: "text.viewfinder")
                Label(tr("图片转 PDF，静态图片或多页 TIFF 按顺序排成 A4，合计最多 10 页。",
                         "Images to PDF accepts stills and multipage TIFFs, up to 10 A4 pages."), systemImage: "photo.stack")
                Text(tr("运行前请解锁并下载原件。输入合计及返回文件各限 32 MiB，文本输出限 2 MiB。仅在本机处理，不自动保存。大文件或超时请改用应用内工具。",
                        "Unlock and download originals first. The input batch and output are each limited to 32 MiB, or 2 MiB for text output. Files are processed locally without autosaving. Use the app for large jobs or timeouts."))
                #else
                Text(tr("系统快捷指令需要单独安装的 iToolbox。兼容版在 LiveContainer 中无法注册操作，可在应用内合并 PDF、提取文字或把图片转成 PDF，再分享或存储结果。",
                        "Shortcuts requires the standalone installation. LiveContainer cannot register these actions. Use the app to merge PDFs, extract text or convert images to PDF, then share or save the result."))
                #endif
            }.font(.footnote).foregroundStyle(.secondary).padding(.vertical, 6)
        } label: {
            Label(tr("快捷指令", "Shortcuts"), systemImage: "square.stack.3d.up")
        }
        .accessibilityIdentifier("document-shortcuts-help")
    }
}
