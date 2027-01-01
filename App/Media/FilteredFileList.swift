import SwiftUI

@MainActor
struct FilteredFileList: View {
    let folder: FilteredFolder
    let format: ImportFormat
    let multiple: Bool
    var changeFolder: (() -> Void)? = nil
    let onSelection: ([ImportItem]) -> Void

    private enum Action: Equatable {
        case check(URL), confirm
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var listingState: FolderListing
    @State private var query = ""
    @State private var descending = false
    @State private var selection = [FilteredFolder.Choice]()
    @State private var action: Action?
    @ScaledMetric(relativeTo: .footnote) private var badgeSize: CGFloat = 26
    private var limit: Int { format == .drive ? DriveRequest.countLimit : 500 }

    init(folder: FilteredFolder, format: ImportFormat, multiple: Bool,
         changeFolder: (() -> Void)? = nil, onSelection: @escaping ([ImportItem]) -> Void) {
        self.folder = folder
        self.format = format
        self.multiple = multiple
        self.changeFolder = changeFolder
        self.onSelection = onSelection
        // The read belongs to the presented sheet, not a transient view task
        // that can be cancelled during the navigation transition.
        _listingState = StateObject(wrappedValue: Self.makeListing(folder: folder, format: format))
    }

    private static func makeListing(folder: FilteredFolder, format: ImportFormat) -> FolderListing {
        #if DEBUG && targetEnvironment(simulator)
        if let test = FileImportSample.delayedListing(folder: folder, format: format) { return test }
        #endif
        return FolderListing(folder: folder, format: format)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ToolboxBackdrop()
                switch listingState.state {
                case .loading:
                    ProgressView(tr("正在读取文件夹…", "Reading folder…"))
                        .accessibilityIdentifier("import-folder-loading")
                case .delayed:
                    VStack(spacing: 12) {
                        ProgressView(tr("文件夹响应较慢…", "This folder is taking longer to open…"))
                        Button(tr("重新读取", "Read again")) { listingState.retry() }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("import-retry-folder")
                    }
                case .timedOut:
                    unavailable(title: tr("读取文件夹超时", "Folder timed out"),
                                message: tr("请重试或检查云盘连接。也可以把文件拷贝到「我的 iPhone」后再试。",
                                            "Try again, check the provider, or copy the files to On My iPhone."))
                case .failed:
                    unavailable(title: tr("无法读取文件夹", "Unable to read folder"),
                                message: tr("请确认选中的是文件夹，并检查访问权限和云盘连接。",
                                            "Make sure you selected a folder. Check permissions and the provider connection."))
                case .ready(let files):
                    if files.isEmpty {
                        unavailable(title: tr("没有符合格式的文件", "No matching files"),
                                    message: tr("只显示当前目录中符合「\(format.label)」要求的文件，不包含子文件夹。",
                                                "Only matching files in this folder are shown. Subfolders are excluded."),
                                    icon: "folder")
                    } else {
                        listing(files)
                            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                                        prompt: "搜索文件名")
                            .toolboxBottomBar(visible: multiple) { actions }
                    }
                }
            }
            .disabled(action != nil)
            .navigationTitle(format.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        action = nil
                        listingState.cancel()
                        dismiss()
                    }
                }
                if let changeFolder {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("换文件夹", action: changeFolder)
                            .disabled(action != nil)
                            .accessibilityIdentifier("import-change-folder")
                    }
                }
                if case .ready(let files) = listingState.state, !files.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("按名称排序", selection: $descending) {
                                Text("名称升序").tag(false)
                                Text("名称降序").tag(true)
                            }
                        } label: {
                            Label("排序", systemImage: "arrow.up.arrow.down")
                        }
                    }
                }
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        .onReceive(listingState.$state) { state in
            switch state {
            case .loading: ImportTrace.mark("folder-reading")
            case .delayed: ImportTrace.mark("folder-delayed")
            case .timedOut: ImportTrace.mark("folder-timeout")
            case .failed: ImportTrace.mark("folder-failed")
            case .ready(let files): ImportTrace.mark(files.isEmpty ? "folder-empty" : "folder-ready")
            }
        }
        #endif
        .task(id: action) {
            guard let action else { return }
            await perform(action)
        }
        .tint(Color.toolboxTint)
    }

    private func listing(_ files: [URL]) -> some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? files : files.filter { $0.lastPathComponent.localizedStandardContains(term) }
        let rows = descending ? Array(matches.reversed()) : matches
        return List {
            Section {
                ForEach(rows, id: \.self) { url in
                    row(url, position: selection.firstIndex { $0.url == url })
                        // Keep the horizontal and vertical padding inside the
                        // button. The checkmark and whitespace are tappable too.
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.toolboxSurface)
                }
            } header: {
                HStack {
                    Label {
                        Text(verbatim: folder.url.lastPathComponent)
                            .lineLimit(1).truncationMode(.middle).privacySensitive()
                    } icon: {
                        Image(systemName: "folder")
                    }
                    Spacer()
                    Text("\(rows.count) 项").monospacedDigit().fixedSize()
                }
                .textCase(nil)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if rows.isEmpty { ContentUnavailableView.search(text: term) }
        }
    }

    private func row(_ url: URL, position: Int?) -> some View {
        let blocked = position == nil && selection.count >= limit
        return Button {
            guard action == nil else { return }
            if let index = selection.firstIndex(where: { $0.url == url }) {
                selection.remove(at: index)
            } else if selection.count < limit {
                action = .check(url)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon(for: url))
                    .symbolRenderingMode(.hierarchical)
                    .font(.title2).foregroundStyle(Color.toolboxTint)
                    .frame(width: 28).accessibilityHidden(true)
                Text(verbatim: url.lastPathComponent)
                    .foregroundStyle(.primary).multilineTextAlignment(.leading)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .truncationMode(.middle).privacySensitive()
                Spacer(minLength: 0)
                if action == .check(url) {
                    ProgressView().frame(width: badgeSize, height: badgeSize)
                } else if multiple {
                    if let position {
                        Text(verbatim: String(position + 1))
                            .font(.footnote.bold().monospacedDigit())
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 5).frame(minWidth: badgeSize, minHeight: badgeSize)
                            .background(Color.toolboxAction, in: Capsule())
                            .fixedSize().accessibilityHidden(true)
                    } else {
                        Circle().strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1.5)
                            .frame(width: badgeSize, height: badgeSize).accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityAddTraits(position == nil ? [] : .isSelected)
        .accessibilityValue(position.map { "已选，第 \($0 + 1) 项" } ?? (multiple ? "未选" : ""))
    }

    private func icon(for url: URL) -> String {
        switch format {
        case .pdf: return "doc.richtext.fill"
        case .documents: return "doc.text.fill"
        case .subtitles: return "captions.bubble.fill"
        case .audiovisual: return "play.square.stack.fill"
        case .images: return "photo.fill"
        case .movies: return "film.fill"
        case .whisperModel: return "waveform.circle.fill"
        case .drive, .localFiles: return "doc.fill"
        case .tableSources: return url.isPDF ? "doc.richtext.fill" : "photo.fill"
        case .spreadsheetFiles: return "tablecells"
        case .zipArchive: return "doc.zipper"
        case .cad: return "cube"
        case .zemax, .codeV: return "camera.aperture"
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            HStack {
                Text(selection.count >= limit ? "已达上限，最多选 \(limit) 项" : "按勾选顺序导入")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("清空") { selection.removeAll() }
                    .fixedSize().frame(minHeight: 44).disabled(selection.isEmpty)
            }
            .font(.subheadline)
            Button {
                guard action == nil, !selection.isEmpty else { return }
                action = .confirm
            } label: {
                HStack {
                    if action == .confirm { ProgressView() }
                    Text(selection.isEmpty ? "导入" : "导入已选的 \(selection.count) 项")
                        .font(.body.weight(.semibold)).monospacedDigit()
                }
                .frame(maxWidth: .infinity, minHeight: 24)
            }
            .toolboxProminent().buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(selection.isEmpty)
        }
    }

    private func unavailable(title: String, message: String,
                             icon: String = "exclamationmark.triangle") -> some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(message)
        } actions: {
            Button(tr("重新读取", "Read again")) { listingState.retry() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("import-retry-folder")
        }
    }

    // Publish a checkmark only after capturing its metadata. The sheet
    // stays alive until any temporary handles are pinned. Cancellation or
    // switching folders must not deliver a late selection.
    private func perform(_ request: Action) async {
        let files: [FilteredFolder.Choice]
        switch request {
        case .check(let url):
            let file = await folder.check(url)
            guard !Task.isCancelled, action == request else { return }
            if multiple {
                selection.append(file)
                action = nil
                return
            }
            files = [file]
        case .confirm:
            files = selection
        }
        let items = await ImportItem.checked(files, format: format, in: folder)
        guard !Task.isCancelled, action == request else { return }
        action = nil
        onSelection(items)
        dismiss()
    }
}
