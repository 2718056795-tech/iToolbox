import SwiftUI
import UniformTypeIdentifiers
#if DEBUG && targetEnvironment(simulator)
import OSLog
#endif

struct ImportRoute: Identifiable {
    let id = UUID()
    let isFolder: Bool
    var singleTap = false
    var direct = false
    static var directFiles: Self { Self(isFolder: false, direct: true) }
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

    var prefersBrowser: Bool {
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

private enum PickerChoice {
    case cancelled, files([ImportItem]), folder(FilteredFolder), invalid(String)
}

/// This host stays in the tool's view tree. In particular, the picker's weak
/// delegate must still exist if UIKit dismisses Files before returning URLs.
private struct ImportPicker: UIViewControllerRepresentable {
    let route: ImportRoute?
    let format: ImportFormat
    let multiple: Bool
    let finish: (PickerChoice) -> Void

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
        private var handingOffFolder = false
        private var transfer = PickerTransfer()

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
            guard configuration?.route?.id != request.route?.id, !handingOffFolder else { return }
            if active != nil { invalidate() }
            configuration = request
            DispatchQueue.main.async { [weak self] in self?.presentIfReady() }
        }

        private func presentIfReady() {
            guard let configuration, active == nil, let route = configuration.route,
                  var presenter = viewIfLoaded?.window?.rootViewController else { return }
            while let modal = presenter.presentedViewController {
                guard !modal.isBeingDismissed, !(modal is UIDocumentPickerViewController) else {
                    finish(.invalid("请等当前窗口关闭后再选择文件。"))
                    return
                }
                presenter = modal
            }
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
            let copy = transfer.begin(configuration.format, folder: folder)
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: copy)
            picker.allowsMultipleSelection = configuration.format.showsOpenButton(
                folder: folder, multiple: configuration.multiple, singleTap: route.singleTap, asCopy: copy)
            picker.shouldShowFileExtensions = true
            let proxy = RequestDelegate(self, id: route.id)
            callback = proxy
            picker.delegate = proxy
            active = picker
            ImportTrace.mark(folder ? "present-folder" : copy ? "present-copy" : "present-open")
            if !configuration.multiple && picker.allowsMultipleSelection {
                ImportTrace.mark("confirm-one")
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
            ImportTrace.mark("picked")
            guard !urls.isEmpty else {
                finish(.invalid(configuration.format.usesOnlySingleFilePicker
                    ? "系统没有返回文件，请重新选择。"
                    : "系统没有返回文件，请重新选择或从「文件」拷贝后粘贴。"))
                return
            }
            transfer.receivedFile()
            if configuration.route?.isFolder == true {
                guard urls.count == 1, let first = urls.first, first.isFileURL else {
                    finish(.invalid("请一次选择一个文件夹。"))
                    return
                }
                finish(.folder(FilteredFolder(url: first)))
            } else if !configuration.multiple && urls.count > 1 {
                finish(.invalid("这里一次只能导入一份文件，请重新选择。"))
            } else {
                // Capture transient files before the provider releases them.
                // Always validate the *returned* path: a host can override
                // the requested transfer mode in either direction.
                finish(.files(ImportItem.documents(urls, format: configuration.format)))
            }
        }

        func cancel(_ id: UUID) {
            guard configuration?.route?.id == id else { return }
            ImportTrace.mark("cancel")
            finish(.cancelled)
        }

        func clearPendingRequest() {
            if configuration != nil { invalidate() }
        }

        func invalidate(dismantling: Bool = false) {
            if dismantling, active != nil { ImportTrace.mark("host-dismantled") }
            active?.delegate = nil
            callback = nil
            active = nil
            configuration = nil
        }

        private func finish(_ choice: PickerChoice) {
            guard let completion = configuration?.finish else { return }
            let picker = active
            invalidate()
            // Files go straight to the session. Only another modal (the
            // filtered folder list) needs to wait for the transition to end.
            if case .folder = choice, let picker {
                handingOffFolder = true
                let show = { [weak self] in
                    self?.handingOffFolder = false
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
    let receive: ([ImportItem]) -> Void
    @State private var listing: FilteredFolder?
    @State private var pendingModel: ImportItem?
    @State private var browsing = false
    @State private var currentFolder: FilteredFolder?

    private var openBrowser: Bool {
        guard let route else { return false }
        return format.prefersBrowser && !route.direct && !route.isFolder
    }

    func body(content: Content) -> some View {
        content
            .background {
                ImportPicker(route: openBrowser ? nil : route, format: format, multiple: multiple) { choice in
                    route = nil
                    switch choice {
                    case .folder(let folder): listing = folder
                    case .files(let files):
                        ImportTrace.mark("receive")
                        receive(files)
                    case .invalid(let reason): issue = reason
                    case .cancelled: break
                    }
                }
                .frame(width: 0, height: 0)
            }
            .onChange(of: route?.id) {
                guard openBrowser else { return }
                route = nil
                issue = nil
                browsing = true
            }
            .sheet(isPresented: $browsing) {
                HostedImportBrowser(folder: $currentFolder, format: format, multiple: multiple, receive: receive)
            }
            .sheet(item: $listing, onDismiss: {
                guard let item = pendingModel else { return }
                pendingModel = nil
                receive([item])
            }) { folder in
                FilteredFileList(folder: folder, format: format, multiple: multiple) { urls in
                    let items = urls.map { ImportItem.selected($0, in: folder, format: format) }
                    // Model selection is nested in the resources sheet. Retain
                    // the directory grant now, but wait until the inner list
                    // has closed before changing the controls presenting it.
                    if format == .whisperModel, items.count == 1 {
                        pendingModel = items[0]
                    } else {
                        receive(items)
                    }
                }
            }
    }
}

/// A folder is granted explicitly and held only while this tool is open.
/// Switching formats rebuilds the listing against that same grant.
private struct HostedImportBrowser: View {
    @Binding var folder: FilteredFolder?
    let format: ImportFormat
    let multiple: Bool
    let receive: ([ImportItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var route: ImportRoute?
    @State private var issue: String?

    var body: some View {
        Group {
            if let folder {
                FilteredFileList(folder: folder, format: format, multiple: multiple,
                                 changeFolder: { route = .folder }) { urls in
                    receive(urls.map { ImportItem.selected($0, in: folder, format: format) })
                }
                .id(folder.id)
            } else {
                NavigationStack {
                    ScrollView {
                        Panel {
                            Label("按文件夹筛选", systemImage: "folder.badge.plus")
                                .font(.headline)
                            Text("在「文件」中进入目标文件夹，点「打开」或「选取」。返回后只显示" + format.label + "文件。")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button { route = .folder } label: {
                                Label("选择文件夹", systemImage: "folder")
                                    .font(.body.weight(.semibold)).foregroundStyle(Color.black.opacity(0.85))
                                    .frame(maxWidth: .infinity, minHeight: 24)
                            }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                            .controlSize(.large).tint(Color.toolboxGlow)
                            .accessibilityIdentifier("import-select-directory")
                            Button { route = .directFiles } label: {
                                Label("直接选择文件", systemImage: "doc")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .accessibilityIdentifier("import-select-direct")
                            Text("直接选择时，容器可能显示全部格式，导入前仍会检查文件类型。")
                                .font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                    }
                    .background(ToolboxBackdrop())
                    .navigationTitle(format.label)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { dismiss() }
                        }
                    }
                }
            }
        }
        .tint(Color.toolboxTint)
        .safeAreaInset(edge: .top) {
            if issue != nil { ImportNotice(message: $issue).padding(.horizontal, 16) }
        }
        .background {
            ImportPicker(route: route, format: format, multiple: multiple) { choice in
                route = nil
                switch choice {
                case .cancelled: break
                case .invalid(let reason): issue = reason
                case .files(let files):
                    receive(files)
                    dismiss()
                case .folder(let selected):
                    issue = nil
                    folder = selected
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

    private var instructions: String {
        if format == .drive { return "也可在「文件」中长按原件并拷贝，回到这里点「粘贴」。" }
        if format == .documents {
            return format.prefersBrowser
                ? "直接选择时可能看到其他格式。若点选后没返回，可取消后重选，或用上方入口按文件夹筛选。"
                : "轻点文件缩略图即可导入。若没有返回，取消后重选一份，再点「打开」。"
        }
        if format.prefersBrowser {
            return "按文件夹筛选时只显示" + format.label + "文件。直接选择时系统可能显示其他格式。"
        }
        return "选择文件夹后只列出" + format.label + "文件。也可在「文件」中拷贝原件再粘贴。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ResponsiveRow {
                Button { route = format.prefersBrowser ? .directFiles : .folder } label: {
                    Label(format.prefersBrowser ? "直接选择文件" : format == .drive ? "从文件夹选择" : "按文件夹筛选",
                          systemImage: format.prefersBrowser ? "doc" : format == .drive ? "folder" : "line.3.horizontal.decrease.circle")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier(format.prefersBrowser ? "import-direct" : "import-folder")
                Spacer(minLength: 0)
                PasteButton(supportedContentTypes: format.contentTypes) { providers in
                    accept(providers)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("import-paste")
            }
            HStack(spacing: 6) {
                Text(instructions)
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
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
            Text("先在「文件」中下载云端原件。选取后未返回，可关闭选择器并重选一次。仍未成功时，用本工具的文件夹入口选择原目录，再点需要的文件。应用只处理本机副本。\n\n容器可能放宽格式限制。按文件夹筛选只列出当前目录中的\(format.label)。旧版 LiveContainer 可能复制整个文件夹。可用单文件或粘贴，也可在 iToolbox 单独设置中开启「修复文件导入」后重启。")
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
                    .foregroundStyle(.orange).accessibilityHidden(true)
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
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
        }
    }
}
