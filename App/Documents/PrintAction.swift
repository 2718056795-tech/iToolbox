import PDFKit
import SwiftUI
import UIKit

/// Supply the single PDF currently displayed by the preview.
@MainActor
struct PrintAction: View {
    let url: URL
    let compact: Bool
    @StateObject private var session = PrintActionSession()

    init(url: URL, compact: Bool = false) {
        self.url = url
        self.compact = compact
    }

    private var available: Bool { UIPrintInteractionController.isPrintingAvailable }
    private var title: String { tr("打印预览", "Print Preview") }
    private var hint: String {
        tr("打开系统打印选项，确认后才打印。", "Opens print options. Confirm there to print.")
    }

    var body: some View {
        Group {
            if compact {
                // Keep a real, stable view in the toolbar for the iPad popover,
                // including while the button switches to its progress indicator.
                ZStack {
                    Button { session.start(url) } label: {
                        ZStack {
                            Image(systemName: "printer").opacity(session.busy ? 0 : (available ? 1 : 0.5))
                            if session.busy { ProgressView().controlSize(.small) }
                        }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(session.busy)
                    .accessibilityLabel(available ? title : tr("打印不可用", "Printing unavailable"))
                    .accessibilityHint(available ? hint : PrintActionFailure.unavailable.notice)
                    .accessibilityIdentifier("document-print-preview")
                }
                .background(PrintButtonAnchor(session: session).allowsHitTesting(false))
                .alert(tr("无法打印", "Unable to Print"), isPresented: Binding(
                    get: { session.failure != nil },
                    set: { if !$0 { session.dismissFailure() } }
                ), presenting: session.failure) { _ in
                    Button(tr("好", "OK"), role: .cancel) {}
                } message: { failure in
                    Text(failure.notice)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if available {
                        Button { session.start(url) } label: {
                            HStack {
                                Label(title, systemImage: "printer")
                                Spacer()
                                if session.busy { ProgressView() }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(session.busy)
                        .background(PrintButtonAnchor(session: session).allowsHitTesting(false))
                        .accessibilityIdentifier("document-print-preview")
                        .accessibilityHint(hint)
                    }
                    if let failure = available ? session.failure : .unavailable {
                        Label(failure.notice, systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("document-print-notice")
                    }
                }
            }
        }
        .onDisappear { session.cancelPreparation() }
        .onChange(of: url) { _, _ in session.cancelPreparation() }
    }
}

private struct PrintButtonAnchor: UIViewRepresentable {
    let session: PrintActionSession

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        session.anchor = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        session.anchor = view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 44, height: 44))
    }
}

enum PrintActionFailure: Error, Equatable {
    case unavailable, invalid, restricted, limitedQuality, busy, presentation, printer
    case screenOnly(Int), unsafePage(Int), interactive

    var notice: String {
        switch self {
        case .screenOnly, .unsafePage, .interactive:
            return message + "\n" + tr(
                "请先永久移除敏感内容，再逐页核对扁平化副本。不要直接分享原件。",
                "Permanently remove sensitive content and check each page of a flattened copy. Avoid sharing the original.")
        case .restricted, .limitedQuality:
            return message + "\n" + tr("请向文档所有者索取允许打印的副本。", "Ask the owner for a copy with printing permitted.")
        default:
            return message + "\n" + tr("可通过分享将 PDF 导出到「文件」。若未显示分享按钮，请先保存副本。",
                                       "Use Share to save the PDF to Files. If Share is hidden, save a copy first.")
        }
    }

    private var message: String {
        switch self {
        case .unavailable:
            return tr("当前设备或系统环境不支持打印。", "Printing is unavailable on this device or host.")
        case .invalid:
            return tr("无法读取此 PDF，请检查本地文件和可用空间。", "Cannot read this PDF. Check the local file and free space.")
        case .restricted:
            return tr("PDF 已锁定或不允许打印。", "This PDF is locked or printing is restricted.")
        case .limitedQuality:
            return tr("此 PDF 只允许低清打印，系统打印面板无法保证此限制。",
                      "This PDF permits only low-resolution printing. The print panel cannot enforce that limit.")
        case .screenOnly(let page):
            return tr("第 \(page) 页有只在屏幕上显示的批注。打印时批注可能消失，露出被遮挡的文字。已阻止打印。",
                      "Page \(page) has a screen-only annotation. Printing could expose hidden text. Printing was blocked.")
        case .unsafePage(let page):
            return tr("第 \(page) 页含批注、表单或动态内容。打印可能露出被遮挡的内容，已阻止打印。",
                      "Annotations, fields or dynamic content on page \(page) could expose covered content. Printing was blocked.")
        case .interactive:
            return tr("此 PDF 含表单、图层、附件或动态设置。打印结果可能与屏幕不同，已阻止打印。",
                      "Forms, layers, attachments or dynamic settings could change the printed result. Printing was blocked.")
        case .busy:
            return tr("已有打印预览，请先将其关闭。", "Close the other print preview first.")
        case .presentation:
            return tr("无法打开系统打印预览，请返回当前文档重试。", "Could not open print preview. Return to the document and try again.")
        case .printer:
            return tr("打印未完成，请检查打印机及连接后重试。", "Printing failed. Check the printer and its connection, then retry.")
        }
    }
}

struct PrintActionItem: Sendable {
    let stage: DocumentHandoff
    let url: URL
    let name: String

    /// Printing permission is independent of PDF copying and editing.
    /// Use a separate PDFKit instance off the main actor and hand UIKit only a URL.
    static func prepare(_ source: URL) async throws -> Self {
        try Task.checkCancellation()
        guard source.isFileURL, source.isPDF else { throw PrintActionFailure.invalid }
        let stage = try DocumentHandoff()
        let url = try stage.snapshot(source, pdf: true)
        guard let pdf = PDFDocument(url: url) else { throw PrintActionFailure.invalid }
        guard !pdf.isLocked, pdf.allowsPrinting else { throw PrintActionFailure.restricted }
        guard let raw = pdf.documentRef else { throw PrintActionFailure.invalid }
        guard raw.isUnlocked, raw.allowsPrinting else { throw PrintActionFailure.restricted }
        guard pdf.isEncrypted == raw.isEncrypted else { throw PrintActionFailure.restricted }
        if raw.isEncrypted {
            // Quartz can report high-quality printing even when /P bit 12 is
            // clear. UIKit cannot cap resolution, so the file bits decide.
            try checkEncryptedPrinting(raw.accessPermissions, file: try Data(contentsOf: url))
            // UIKit reopens the URL without PDFKit's session. Require the same
            // rights on a fresh open of the exact bytes it will receive.
            guard let snapshot = CGPDFDocument(url as CFURL), snapshot.isEncrypted,
                  snapshot.isUnlocked, snapshot.allowsPrinting else { throw PrintActionFailure.restricted }
            try checkEncryptedPrinting(snapshot.accessPermissions, file: try Data(contentsOf: url))
        }
        guard pdf.pageCount > 0, pdf.pageCount == raw.numberOfPages, let catalog = raw.catalog else {
            throw PrintActionFailure.invalid
        }
        try checkCatalog(catalog)
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = pdf.page(at: index), let ref = page.pageRef, let dictionary = ref.dictionary,
                      PDFRaster.preview.layout(mediaBox: ref.getBoxRect(.mediaBox), cropBox: ref.getBoxRect(.cropBox),
                                               sourceRotation: Int(ref.rotationAngle), rotation: 0) != nil else {
                    throw PrintActionFailure.invalid
                }
                try checkPage(page, dictionary: dictionary, number: index + 1)
            }
        }
        try Task.checkCancellation()
        return Self(stage: stage, url: url, name: source.lastPathComponent)
    }

    static func checkPrintPermissions(_ permissions: CGPDFAccessPermissions) throws {
        // High quality only qualifies an existing grant to print. UIKit cannot
        // enforce a resolution cap when given a ready-to-print PDF.
        guard permissions.contains(.allowsLowQualityPrinting) else { throw PrintActionFailure.restricted }
        guard permissions.contains(.allowsHighQualityPrinting) else { throw PrintActionFailure.limitedQuality }
    }

    /// Last `/P` integer in the file. Encrypted permission bits are not encrypted.
    static func permissionValue(in data: Data) -> Int32? {
        guard let text = String(data: data, encoding: .isoLatin1),
              let regex = try? NSRegularExpression(pattern: #"/P\s+(-?\d+)(?!\s+\d+\s+R)"#) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.matches(in: text, range: range).last,
              let digits = Range(match.range(at: 1), in: text) else { return nil }
        return Int32(text[digits])
    }

    static func checkFilePermissions(_ data: Data) throws {
        guard let value = permissionValue(in: data) else { throw PrintActionFailure.restricted }
        let bits = UInt32(bitPattern: value)
        guard bits & (1 << 2) != 0 else { throw PrintActionFailure.restricted }
        guard bits & (1 << 11) != 0 else { throw PrintActionFailure.limitedQuality }
    }

    static func checkEncryptedPrinting(_ permissions: CGPDFAccessPermissions, file: Data) throws {
        // The file's /P bits decide. Quartz has reported high-quality printing
        // even when bit 12 is clear, and UIKit cannot cap the print resolution.
        if !permissions.contains(.allowsLowQualityPrinting),
           permissionValue(in: file).map({ UInt32(bitPattern: $0) & (1 << 2) == 0 }) ?? true {
            throw PrintActionFailure.restricted
        }
        try checkFilePermissions(file)
    }

    private static func has(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Bool {
        var object: CGPDFObjectRef?
        return CGPDFDictionaryGetObject(dictionary, key, &object)
    }

    private static func checkCatalog(_ catalog: CGPDFDictionaryRef) throws {
        // Form trees (including XFA), print actions and optional-content
        // visibility can change output without any PDFKit page annotations.
        if ["AcroForm", "OCProperties", "AA", "Perms", "Collection", "AF"].contains(where: { has(catalog, $0) }) {
            throw PrintActionFailure.interactive
        }
        if has(catalog, "Names") {
            var names: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
                  !has(names, "EmbeddedFiles"), !has(names, "JavaScript") else {
                throw PrintActionFailure.interactive
            }
        }
        // An initial destination array is ordinary navigation. An action
        // dictionary can also run scripts or toggle layers when opening.
        var action: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(catalog, "OpenAction", &action), let action {
            var verb: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(action, "S", &verb), let verb,
                  String(cString: verb) == "GoTo", !has(action, "Next") else {
                throw PrintActionFailure.interactive
            }
        }
    }

    private static func checkPage(_ page: PDFPage, dictionary: CGPDFDictionaryRef, number: Int) throws {
        // Passing the original bytes preserves the page quality, but UIKit
        // cannot promise to print even a flagged annotation's appearance.

        // The shared check allows only plain links without a border or
        // appearance stream, including in raw Annots skipped by PDFKit.
        guard try PDFTextVisibility.isUncovered(page) else {
            let screenOnly = page.annotations.contains { annotation in
                let link = annotation.type == "Link" || annotation.type == "/Link"
                return annotation.shouldDisplay && !annotation.shouldPrint && (!link || annotation.hasAppearanceStream)
            }
            throw screenOnly ? PrintActionFailure.screenOnly(number) : PrintActionFailure.unsafePage(number)
        }
        guard !has(dictionary, "AA"), !has(dictionary, "AF") else { throw PrintActionFailure.unsafePage(number) }
        guard has(dictionary, "Annots") else { return }
        var list: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &list), let list else {
            throw PrintActionFailure.unsafePage(number)
        }
        for index in 0..<CGPDFArrayGetCount(list) {
            try Task.checkCancellation()
            var item: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(list, index, &item), let item,
                  !["AA", "OC", "MK", "IC", "AF"].contains(where: { has(item, $0) }) else {
                throw PrintActionFailure.unsafePage(number)
            }
        }
    }
}

@MainActor
protocol PrintActionPresenting {
    var available: Bool { get }
    func present(_ item: PrintActionItem, from anchor: UIView, completion: @escaping @MainActor (Error?) -> Void) throws -> Bool
    func clear()
}

@MainActor
private struct SystemPrintPreview: PrintActionPresenting {
    var available: Bool { UIPrintInteractionController.isPrintingAvailable }

    func present(_ item: PrintActionItem, from anchor: UIView, completion: @escaping @MainActor (Error?) -> Void) throws -> Bool {
        guard let window = anchor.window, window.windowScene?.activationState == .foregroundActive,
              !anchor.bounds.isEmpty else { throw PrintActionFailure.presentation }
        guard UIPrintInteractionController.canPrint(item.url) else { throw PrintActionFailure.invalid }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        info.jobName = item.name
        controller.printInfo = info
        controller.printingItem = item.url
        let handler: UIPrintInteractionController.CompletionHandler = { _, _, error in
            // Closing the sheet without printing is a normal cancellation.
            Task { @MainActor in completion(error) }
        }
        if window.traitCollection.userInterfaceIdiom == .pad {
            return controller.present(from: anchor.bounds, in: anchor, animated: true, completionHandler: handler)
        }
        return controller.present(animated: true, completionHandler: handler)
    }

    func clear() {
        let controller = UIPrintInteractionController.shared
        controller.printingItem = nil
        controller.printInfo = nil
    }
}

@MainActor
final class PrintActionSession: ObservableObject {
    // UIKit has one shared controller across all windows. Keep the snapshot
    // alive through dismissal even if SwiftUI removes the originating row.
    private static var active: PrintActionItem?
    private let presenter: any PrintActionPresenting
    private(set) var preparation: Task<Void, Never>?
    weak var anchor: UIView?
    @Published private(set) var busy = false
    @Published private(set) var failure: PrintActionFailure?

    init(presenter: (any PrintActionPresenting)? = nil) {
        self.presenter = presenter ?? SystemPrintPreview()
    }

    func dismissFailure() { failure = nil }

    func cancelPreparation() {
        preparation?.cancel()
        failure = nil
    }

    func start(_ url: URL) {
        guard !busy else { return }
        failure = nil
        guard presenter.available else { failure = .unavailable; return }
        guard Self.active == nil else { failure = .busy; return }
        busy = true
        preparation = Task {
            defer { preparation = nil }
            do {
                let item = try await PrintActionItem.prepare(url)
                try Task.checkCancellation()
                guard let anchor else { throw PrintActionFailure.presentation }
                guard presenter.available else { throw PrintActionFailure.unavailable }
                guard Self.active == nil else { throw PrintActionFailure.busy }
                let token = item.url
                Self.active = item
                do {
                    let visible = try presenter.present(item, from: anchor) { [self] error in
                        finish(token, failure: error == nil ? nil : .printer)
                    }
                    if !visible { finish(token, failure: .presentation) }
                } catch {
                    // Presentation checks failed before assigning UIKit's print item.
                    Self.active = nil
                    throw error
                }
            } catch {
                failure = Task.isCancelled ? nil : (error as? PrintActionFailure ?? .invalid)
                busy = false
            }
        }
    }

    private func finish(_ token: URL, failure: PrintActionFailure?) {
        guard Self.active?.url == token else { return }
        presenter.clear()
        Self.active = nil
        self.failure = failure
        busy = false
    }
}
