import SwiftUI
import UniformTypeIdentifiers

enum ImportRoute: String, Identifiable {
    case files, folder
    var id: String { rawValue }
}

private struct ImportPicker: UIViewControllerRepresentable {
    let route: ImportRoute
    let format: ImportFormat
    let multiple: Bool
    let finish: ([URL]?) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let folder = route == .folder
        // Files materializes the document first. A directory is instead
        // requested in place, so we can list its names without copying it.
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: folder ? [.folder] : format.contentTypes, asCopy: !folder)
        picker.allowsMultipleSelection = !folder && multiple
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        #if DEBUG && targetEnvironment(simulator)
        if let directory = FileImportSample.directoryIfRequested() {
            picker.directoryURL = directory
        }
        #endif
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var completion: (([URL]?) -> Void)?
        init(_ completion: @escaping ([URL]?) -> Void) { self.completion = completion }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            complete(nil)
        }

        private func complete(_ urls: [URL]?) {
            let callback = completion
            completion = nil
            callback?(urls)
        }
    }
}

struct DocumentImport: ViewModifier {
    @Binding var route: ImportRoute?
    let format: ImportFormat
    let multiple: Bool
    @Binding var issue: String?
    let receive: ([ImportItem]) -> Void

    private enum Choice {
        case files([ImportItem]), folder(FilteredFolder), invalid(String)
    }

    @State private var pending: Choice?
    @State private var listing: FilteredFolder?

    func body(content: Content) -> some View {
        content
            .sheet(item: $route, onDismiss: deliver) { option in
                #if DEBUG && targetEnvironment(simulator)
                if option == .folder, ProcessInfo.processInfo.arguments.contains("-itb-folder-fixture"),
                   let directory = FileImportSample.directoryIfRequested() {
                    Color.clear.onAppear { finish([directory], for: option) }
                } else {
                    picker(option)
                }
                #else
                picker(option)
                #endif
            }
            .sheet(item: $listing, onDismiss: deliver) { folder in
                FilteredFileList(folder: folder, format: format, multiple: multiple) { urls in
                    pending = .files(urls.map { .selected($0, in: folder, format: format) })
                }
            }
    }

    private func picker(_ option: ImportRoute) -> some View {
        ImportPicker(route: option, format: format, multiple: multiple) { urls in
            finish(urls, for: option)
        }
        .ignoresSafeArea()
    }

    private func finish(_ urls: [URL]?, for option: ImportRoute) {
        defer { route = nil }
        guard let urls else { return }  // Deliberate cancellation.
        if urls.isEmpty {
            pending = .invalid("系统没有返回文件，请重新选择或从「文件」拷贝后粘贴。")
        } else if option == .folder {
            guard urls.count == 1, let first = urls.first, first.isFileURL else {
                pending = .invalid("请一次选择一个文件夹。")
                return
            }
            pending = .folder(FilteredFolder(url: first))
        } else if !multiple && urls.count > 1 {
            pending = .invalid("这里一次只能导入一份文件，请重新选择。")
        } else {
            pending = .files(urls.map { .picked($0, format: format, captureNow: urls.count <= 16) })
        }
    }

    /// Capture access in the delegate, but begin work after UIKit's dismissal.
    /// Presenting the next sheet or an error during dismissal can lose it.
    private func deliver() {
        let result = pending
        pending = nil
        switch result {
        case .folder(let folder): listing = folder
        case .files(let files): receive(files)
        case .invalid(let reason): issue = reason
        case nil: break
        }
    }
}

struct ImportAlternatives: View {
    let format: ImportFormat
    @Binding var route: ImportRoute?
    let receive: ([ImportItem]) -> Void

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
                .accessibilityIdentifier("import-paste")
            }
            Text("选择文件夹后只列出\(format.label)。也可以在「文件」中拷贝原件再粘贴。")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                        .foregroundStyle(.secondary).frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
            }
            .padding(14)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
        }
    }
}
