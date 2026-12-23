import SwiftUI
import UniformTypeIdentifiers
#if DEBUG && targetEnvironment(simulator)
import OSLog
#endif

enum ImportRoute: String, Identifiable {
    case files, folder
    var id: String { rawValue }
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
    }

    static func dismantleUIViewController(_ controller: Host, coordinator: ()) {
        controller.invalidate()
    }

    final class Host: UIViewController, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        private var configuration: ImportPicker?
        private var active: UIDocumentPickerViewController?
        private var observation: Task<Void, Never>?
        private var handingOffFolder = false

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
            guard configuration == nil, !handingOffFolder else { return }
            configuration = request
            DispatchQueue.main.async { [weak self] in self?.presentIfReady() }
        }

        private func presentIfReady() {
            guard let configuration, active == nil, viewIfLoaded?.window != nil else { return }
            let folder = configuration.route == .folder
            #if DEBUG && targetEnvironment(simulator)
            let directory = FileImportSample.directoryIfRequested()
            if folder, let directory, ProcessInfo.processInfo.arguments.contains("-itb-folder-fixture") {
                finish(.folder(FilteredFolder(url: directory)))
                return
            }
            #endif

            // In-place selection avoids a dependency on the host's Inbox.
            // We make our own coordinated, read-only working copy afterwards.
            let picker = UIDocumentPickerViewController(
                forOpeningContentTypes: folder ? [.folder] : configuration.format.contentTypes, asCopy: false)
            picker.allowsMultipleSelection = !folder && configuration.multiple
            picker.shouldShowFileExtensions = true
            picker.delegate = self
            picker.modalPresentationStyle = .pageSheet
            picker.presentationController?.delegate = self
            #if DEBUG && targetEnvironment(simulator)
            if let directory { picker.directoryURL = directory }
            #endif
            active = picker
            ImportTrace.mark("present")
            present(picker, animated: true)
            observeDismissal(of: picker)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard controller === active, let configuration else { return }
            ImportTrace.mark("picked")
            guard !urls.isEmpty else {
                finish(.invalid("系统没有返回文件，请重新选择或从「文件」拷贝后粘贴。"))
                return
            }
            if configuration.route == .folder {
                guard urls.count == 1, let first = urls.first, first.isFileURL else {
                    finish(.invalid("请一次选择一个文件夹。"))
                    return
                }
                finish(.folder(FilteredFolder(url: first)))
            } else if !configuration.multiple && urls.count > 1 {
                finish(.invalid("这里一次只能导入一份文件，请重新选择。"))
            } else {
                // Retain every scope inside the delegate. Opening, coordinating
                // and reading the contents happen on the document worker.
                finish(.files(urls.map {
                    .document($0, format: configuration.format, captureCopyNow: urls.count <= 16)
                }))
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard controller === active else { return }
            ImportTrace.mark("cancel")
            finish(.cancelled)
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            guard presentationController.presentedViewController === active else { return }
            ImportTrace.mark("swipe")
            finish(.cancelled)
        }

        // Some hosts lose the delegate callback if the Files service exits.
        // Never time out an open picker or an iCloud transfer still on screen.
        private func observeDismissal(of picker: UIDocumentPickerViewController) {
            observation = Task { [weak self, weak picker] in
                var gone = 0
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                    guard let self, let picker, self.active === picker else { return }
                    if UIApplication.shared.applicationState == .active,
                       picker.presentingViewController == nil, picker.viewIfLoaded?.window == nil,
                       !picker.isBeingDismissed, !picker.isBeingPresented {
                        gone += 1
                        if gone >= 3 {
                            ImportTrace.mark("missing-callback")
                            self.finish(.invalid("未收到「文件」的选择结果。请重试或在「文件」中拷贝后粘贴。"))
                            return
                        }
                    } else { gone = 0 }
                }
            }
        }

        func invalidate() {
            observation?.cancel()
            observation = nil
            active?.delegate = nil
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

    func body(content: Content) -> some View {
        content
            .background {
                ImportPicker(route: route, format: format, multiple: multiple) { choice in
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
            .sheet(item: $listing) { folder in
                FilteredFileList(folder: folder, format: format, multiple: multiple) { urls in
                    receive(urls.map { .selected($0, in: folder, format: format) })
                }
            }
    }
}

struct ImportAlternatives: View {
    let format: ImportFormat
    @Binding var route: ImportRoute?
    let receive: ([ImportItem]) -> Void
    @State private var help = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ResponsiveRow {
                Button { route = .folder } label: {
                    Label("按文件夹筛选", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("import-folder")
                Spacer(minLength: 0)
                PasteButton(supportedContentTypes: format.contentTypes) { providers in
                    accept(providers)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("import-paste")
            }
            HStack(spacing: 6) {
                Text("选择文件夹后只列出\(format.label)。也可以在「文件」中拷贝原件再粘贴。")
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
            Text("请先在「文件」中下载云端原件。系统页面可能显示其他格式，按文件夹筛选只列当前目录的\(format.label)。\n\n如在 LiveContainer 点「打开」没反应，请在 iToolbox 单独设置里开启「修复文件导入」后重启应用。旧方法可能复制整份文件夹，建议改用单文件或粘贴。")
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
