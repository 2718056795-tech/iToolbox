import SwiftUI
import UniformTypeIdentifiers
#if DEBUG && targetEnvironment(simulator)
import OSLog
#endif

struct ImportRoute: Identifiable {
    // The owning tool can share read state across presentations. This stores
    // only the transfer mode and read outcome, never the picked URL or access.
    @MainActor final class History {
        var transfer = PickerTransfer()
        var onDocumentStart: (() -> Void)?
    }

    let id = UUID()
    let isFolder: Bool
    var singleTap = false
    var noteOpening: NoteDocumentOpening = .initial
    var history: History?
    static var singleFile: Self { Self(isFolder: false, singleTap: true) }
    static var files: Self { Self(isFolder: false) }
    static var folder: Self { Self(isFolder: true) }
}

private extension ImportFormat {
    // LiveContainer replaces even an exact UTType with [.item, .folder].
    // Look for the guest marker in our own bundle, never read its contents.
    static let hasWidePicker: Bool = {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-itb-hosted-filter") { return true }
        #endif
        let marker = Bundle.main.bundleURL.appendingPathComponent("LCAppInfo.plist")
        return FileManager.default.fileExists(atPath: marker.path)
    }()

    var reusesFolder: Bool {
        self != .drive && self != .whisperModel && !usesOnlySingleFilePicker && Self.hasWidePicker
    }

    var usesOnlySingleFilePicker: Bool {
        self == .cad || self == .zemax || self == .codeV
    }
}

enum ImportTrace {
    static func mark(_ event: String) {
        #if DEBUG && targetEnvironment(simulator)
        guard ProcessInfo.processInfo.arguments.contains("-itb-picker-fixture") else { return }
        Logger(subsystem: "tech.itoolbox.dev.import", category: "Flow")
            .notice("ITB_PICKER \(event, privacy: .public)")
        #endif
    }
}

fileprivate enum PickerChoice {
    case cancelled, files([ImportItem]), folder(FilteredFolder), invalid(String)
}

/// This host stays in the tool's view tree. In particular, the picker's weak
/// delegate must still exist if UIKit dismisses Files before returning URLs.
struct ImportPicker: UIViewControllerRepresentable {
    let route: ImportRoute?
    let format: ImportFormat
    let multiple: Bool
    private let isCurrent: () -> Bool
    private let finish: (PickerChoice) -> Void

    fileprivate init(route current: Binding<ImportRoute?>, format: ImportFormat, multiple: Bool,
                     finish: @escaping (PickerChoice) -> Void) {
        let request = current.wrappedValue
        route = request
        self.format = format
        self.multiple = multiple
        let isCurrent = { request != nil && current.wrappedValue?.id == request?.id }
        self.isCurrent = isCurrent
        self.finish = { choice in
            // SwiftUI may not yet have updated Host, or a folder transition
            // may have deferred this completion past a second request.
            guard isCurrent() else {
                ImportTrace.mark("stale-delivery")
                return
            }
            current.wrappedValue = nil
            finish(choice)
        }
    }

    func makeUIViewController(context: Context) -> Host { Host() }

    func updateUIViewController(_ controller: Host, context: Context) {
        if route != nil { controller.request(self) }
        else { controller.clearPendingRequest() }
    }

    static func dismantleUIViewController(_ controller: Host, coordinator: ()) {
        controller.invalidate(dismantling: true)
    }

    // A host may wrap the picker. Identify callbacks by the request that
    // created the delegate, not the UIKit controller passed back by the host.
    @MainActor private final class RequestDelegate: NSObject, UIDocumentPickerDelegate {
        weak var owner: Host?
        let id: UUID

        init(_ owner: Host, id: UUID) { self.owner = owner; self.id = id }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            owner?.picked(urls, for: id)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentAt url: URL) {
            owner?.picked([url], for: id)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            owner?.cancel(id)
        }
    }

    final class Host: UIViewController {
        private var configuration: ImportPicker?
        private var callback: RequestDelegate?
        private var active: UIDocumentPickerViewController?
        private var handingOffFolder: UUID?
        private let localHistory = ImportRoute.History()
        private var history: ImportRoute.History { configuration?.route?.history ?? localHistory }
        private var presentAttempts = 0

        override func loadView() {
            let anchor = UIView()
            anchor.backgroundColor = .clear
            anchor.isUserInteractionEnabled = false
            view = anchor
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            presentIfReady()
        }

        func request(_ request: ImportPicker) {
            // Files can be displayed out of process with a nil presentingViewController
            // and no local window. Never expire the delegate based on either.
            // A new user tap can replace a request whose service exited silently.
            guard let id = request.route?.id, configuration?.route?.id != id, handingOffFolder != id,
                  request.isCurrent() else { return }
            if active != nil || handingOffFolder != nil { invalidate() }
            configuration = request
            presentAttempts = 0
            DispatchQueue.main.async { [weak self] in
                guard self?.configuration?.route?.id == id else { return }
                self?.presentIfReady()
            }
        }

        private func retryPresent() {
            guard let id = configuration?.route?.id, active == nil, presentAttempts < 20 else {
                if configuration != nil, active == nil {
                    finish(.invalid("请等当前窗口关闭后再选择文件。"))
                }
                return
            }
            presentAttempts += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard self?.configuration?.route?.id == id else { return }
                self?.presentIfReady()
            }
        }

        private func presentIfReady() {
            guard handingOffFolder == nil, let configuration, active == nil, let route = configuration.route else { return }
            guard configuration.isCurrent() else {
                invalidate()
                return
            }
            guard var presenter = viewIfLoaded?.window?.rootViewController else {
                retryPresent()
                return
            }
            while let modal = presenter.presentedViewController {
                if modal.isBeingDismissed || modal is UIDocumentPickerViewController {
                    retryPresent()
                    return
                }
                presenter = modal
            }
            presentAttempts = 0
            let folder = route.isFolder
            #if DEBUG && targetEnvironment(simulator)
            if folder, ProcessInfo.processInfo.arguments.contains("-itb-folder-fixture"),
               let directory = FileImportSample.directoryIfRequested() {
                finish(.folder(FilteredFolder(url: directory)))
                return
            }
            #endif

            // A folder grant always opens in place.
            let types = folder ? [UTType.folder] : configuration.format.contentTypes
            guard !types.isEmpty else {
                finish(.invalid(configuration.format.usesOnlySingleFilePicker
                    ? "系统没有识别此文件类型。"
                    : "系统没有识别此文件类型，请按文件夹筛选。"))
                return
            }
            let copy = history.transfer.begin(configuration.format, folder: folder)
            if configuration.format == .documents && !folder, let notify = history.onDocumentStart {
                DispatchQueue.main.async { notify() }
            }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: copy)
            picker.allowsMultipleSelection = configuration.format.showsOpenButton(
                folder: folder, multiple: configuration.multiple, singleTap: route.singleTap,
                copying: copy, noteOpening: route.noteOpening)
            picker.shouldShowFileExtensions = true
            let proxy = RequestDelegate(self, id: route.id)
            callback = proxy
            picker.delegate = proxy
            active = picker
            ImportTrace.mark(folder ? "present-folder" : copy ? "present-copy" : "present-open")
            if !configuration.multiple && picker.allowsMultipleSelection {
                ImportTrace.mark("confirm-one")
            } else if !folder && !configuration.multiple && configuration.format == .documents {
                ImportTrace.mark("single-one")
            }
            presenter.present(picker, animated: true) {
                ImportTrace.mark("presented")
            }
        }

        func picked(_ urls: [URL], for id: UUID) {
            guard let configuration, configuration.route?.id == id else {
                ImportTrace.mark("stale-picked")
                return
            }
            // A newer route can share this history before updateUIViewController
            // runs. Never open a stale URL or mark the unanswered copy successful.
            guard configuration.isCurrent() else {
                finish(.cancelled)
                return
            }
            ImportTrace.mark("picked")
            guard !urls.isEmpty else {
                finish(.invalid(configuration.format.usesOnlySingleFilePicker
                    ? "系统没有返回文件，请重新选择。"
                    : "系统没有返回文件，请重新选择或从「文件」拷贝后粘贴。"))
                return
            }
            if configuration.route?.isFolder == true {
                history.transfer.finish(receivedURL: true)
                guard urls.count == 1, let first = urls.first, first.isFileURL else {
                    finish(.invalid("请一次选择一个文件夹。"))
                    return
                }
                finish(.folder(FilteredFolder(url: first)))
            } else if !configuration.multiple && urls.count > 1 {
                history.transfer.finish(receivedURL: true)
                finish(.invalid("这里一次只能导入一份文件，请重新选择。"))
            } else {
                // Capture transient files before the provider releases them.
                // Always validate the *returned* path: a host can override
                // the requested transfer mode in either direction.
                let items = history.transfer.capture(urls, format: configuration.format)
                finish(.files(items))
            }
        }

        func cancel(_ id: UUID) {
            guard let configuration, configuration.route?.id == id else { return }
            if configuration.isCurrent() {
                history.transfer.finish(receivedURL: false)
                ImportTrace.mark("cancel")
            }
            finish(.cancelled)
        }

        func clearPendingRequest() {
            if configuration != nil || handingOffFolder != nil { invalidate() }
        }

        func invalidate(dismantling: Bool = false) {
            if dismantling, active != nil || handingOffFolder != nil { ImportTrace.mark("host-dismantled") }
            active?.delegate = nil
            callback = nil
            active = nil
            handingOffFolder = nil
            configuration = nil
            presentAttempts = 0
        }

        private func finish(_ choice: PickerChoice) {
            guard let configuration, let id = configuration.route?.id else { return }
            let completion = configuration.finish
            let picker = active
            invalidate()
            // Files go straight to the session. Only another modal (the
            // filtered folder list) needs to wait for the transition to end.
            if case .folder = choice, let picker {
                handingOffFolder = id
                let show = { [weak self] in
                    guard let self, self.handingOffFolder == id else {
                        ImportTrace.mark("stale-delivery")
                        return
                    }
                    self.handingOffFolder = nil
                    completion(choice)
                }
                if picker.isBeingDismissed, let transition = picker.transitionCoordinator,
                   transition.animate(alongsideTransition: nil, completion: { _ in show() }) {
                    return
                }
                if picker.presentingViewController != nil && !picker.isBeingDismissed {
                    picker.dismiss(animated: true, completion: show)
                    return
                }
                DispatchQueue.main.async { show() }
            } else {
                completion(choice)
                if let picker, picker.presentingViewController != nil, !picker.isBeingDismissed {
                    picker.dismiss(animated: true)
                }
            }
        }
    }
}

struct DocumentImport: ViewModifier {
    @Binding var route: ImportRoute?
    let format: ImportFormat
    let multiple: Bool
    @Binding var issue: String?
    var onCancel: (() -> Void)? = nil
    let receive: ([ImportItem]) -> Void
    private struct Listing: Identifiable {
        let folder: FilteredFolder
        let receive: ([ImportItem]) -> Void
        let endRequest: (() -> Void)?
        var id: UUID { folder.id }
    }
    @State private var listing: Listing?
    @State private var pendingModel: ImportItem?
    @State private var currentFolder: FilteredFolder?

    // Only an explicit folder request may reuse a guest's directory grant.
    // Every file action presents the system picker, even after browsing a folder.
    private var reuseFolder: Bool {
        route?.isFolder == true && format.reusesFolder && currentFolder != nil
    }

    // Closing the list (including a swipe) ends an unconsumed Notes
    // request. Only its own token can be retired, even for a reused grant.
    private var presentedListing: Binding<Listing?> {
        guard onCancel != nil else { return $listing }
        return Binding(get: { listing }, set: { next in
            let previous = listing
            listing = next
            if next == nil { previous?.endRequest?() }
        })
    }

    var picker: ImportPicker {
        ImportPicker(route: reuseFolder ? .constant(nil) : $route, format: format, multiple: multiple) { choice in
            switch choice {
            case .folder(let folder):
                if format.reusesFolder { currentFolder = folder }
                listing = Listing(folder: folder, receive: receive, endRequest: onCancel)
            case .files(let files):
                ImportTrace.mark("receive")
                receive(files)
            case .invalid(let reason): issue = reason
            case .cancelled: onCancel?()
            }
        }
    }

    func body(content: Content) -> some View {
        content
            .background { picker.frame(width: 0, height: 0) }
            .onChange(of: route?.id) { _, id in
                guard let id, id == route?.id, reuseFolder, let currentFolder else { return }
                route = nil
                issue = nil
                listing = Listing(folder: currentFolder, receive: receive, endRequest: onCancel)
            }
            .sheet(item: presentedListing, onDismiss: {
                guard let item = pendingModel else { return }
                pendingModel = nil
                receive([item])
            }) { selection in
                let folder = selection.folder
                if format.reusesFolder {
                    FolderBrowser(initial: folder, format: format, multiple: multiple,
                                  changed: { currentFolder = $0 }, receive: selection.receive)
                } else {
                    FilteredFileList(folder: folder, format: format, multiple: multiple) { items in
                        // Keep the model's grant until the inner sheet has closed.
                        if format == .whisperModel, items.count == 1 {
                            pendingModel = items[0]
                        } else {
                            selection.receive(items)
                        }
                    }
                }
            }
    }
}

/// Shown only after a directory was granted. The original list remains
/// available if the user cancels a request to switch directories.
private struct FolderBrowser: View {
    let initial: FilteredFolder
    let format: ImportFormat
    let multiple: Bool
    let changed: (FilteredFolder) -> Void
    let receive: ([ImportItem]) -> Void
    @State private var replacement: FilteredFolder?
    @State private var route: ImportRoute?
    @State private var issue: String?

    var body: some View {
        let folder = replacement ?? initial
        FilteredFileList(folder: folder, format: format, multiple: multiple,
                         changeFolder: { route = .folder }, onSelection: receive)
        .id(folder.id)
        .safeAreaInset(edge: .top) {
            if issue != nil { ImportNotice(message: $issue).padding(.horizontal, 16) }
        }
        .background {
            ImportPicker(route: $route, format: format, multiple: false) { choice in
                switch choice {
                case .cancelled: break
                case .invalid(let reason): issue = reason
                case .files: issue = "请选择文件夹。"
                case .folder(let selected):
                    issue = nil
                    replacement = selected
                    changed(selected)
                }
            }
            .frame(width: 0, height: 0)
        }
    }
}

struct ImportAlternatives: View {
    let format: ImportFormat
    @Binding var route: ImportRoute?
    let receive: ([ImportItem]) -> Void
    @State private var help = false

    static var noteRetryHelp: String {
        let message = "若仍停在「文件」，请取消或下拉关闭。可在「文件」中拷贝文档，回来点「粘贴」，或点「按文件夹筛选」选择所在目录。"
        return ImportFormat.hasWidePicker ? message + "旧版容器可能复制整个目录。" : message
    }

    private var folderHelp: String {
        if format == .drive {
            return "从文件夹选择时只列出可共享文件。文件名含扩展名最多 \(DriveRequest.nameByteLimit) 个 UTF-8 字节，过长请先在「文件」中缩短。"
        }
        return "按文件夹筛选只列出当前目录中的\(format.label)。"
    }

    var body: some View {
        ResponsiveRow {
            Button { route = .folder } label: {
                Label(format == .drive ? "从文件夹选择" : "按文件夹筛选",
                      systemImage: format == .drive ? "folder" : "line.3.horizontal.decrease.circle")
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("import-folder")
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                PasteButton(supportedContentTypes: format.contentTypes) { providers in
                    accept(providers)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("import-paste")
                Button { help = true } label: {
                    Label("导入帮助", systemImage: "questionmark.circle").labelStyle(.iconOnly)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("导入帮助", isPresented: $help) {
            Button("好", role: .cancel) {}
        } message: {
            Text("先在「文件」中下载云端原件。选择后没有返回，请取消并重选一次。\(format.supportsDocumentCopy ? "重选时会尝试另一种读取方式，原件保持不变。" : "")仍未成功时，可从原目录筛选，或在「文件」拷贝后粘贴。\n\n容器可能放宽格式限制。\(folderHelp)旧版 LiveContainer 可能复制整个文件夹。可用单文件或粘贴，也可在 Bench 单独设置中开启「修复文件导入」后重启。")
        }
        .onDrop(of: format.contentTypes, isTargeted: nil) { providers in
            guard !providers.isEmpty else { return false }
            accept(providers)
            return true
        }
    }

    private func accept(_ providers: [NSItemProvider]) {
        receive(providers.map { .pasted($0, format: format) })
    }
}

struct ImportNotice: View {
    @Binding var message: String?

    var body: some View {
        if let message {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.toolboxWarning).accessibilityHidden(true)
                Text(verbatim: message).font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .privacySensitive()
                    .accessibilityIdentifier("import-error")
                Button { self.message = nil } label: {
                    Label("关闭提示", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary).frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
            }
            .padding(14)
            .background(Color.toolboxWarning.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}
