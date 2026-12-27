import QuickLook
import SwiftUI

struct LibraryRows: View {
    @Environment(DocumentLibrary.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    let hits: [LibrarySearch.Hit]
    let grid: Bool
    let recent: Bool
    var comparing = false

    var body: some View {
        if grid && !typeSize.isAccessibilitySize {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16, alignment: .top)], spacing: 20) {
                ForEach(hits) { hit in
                    LibraryRow(hit: hit, grid: true, recent: recent, comparing: comparing)
                }
            }
        } else {
            ForEach(hits) { hit in
                LibraryRow(hit: hit, grid: false, recent: recent, comparing: comparing)
                    .swipeActions(allowsFullSwipe: false) {
                        Button(tr("删除副本", "Delete Copy"), systemImage: "trash", role: .destructive) {
                            library.removal = .file(hit.file)
                        }
                        Button(tr("编辑标签", "Edit Tags"), systemImage: "tag") { library.editing = hit.file }
                            .tint(.indigo)
                    }
            }
        }
    }
}

private struct LibraryRow: View {
    @Environment(\.scenePhase) private var phase
    @Environment(DocumentLibrary.self) private var library
    let hit: LibrarySearch.Hit
    let grid: Bool
    let recent: Bool
    let comparing: Bool

    private var file: LibraryFile { hit.file }
    private var batch: DocumentRecord? { library.batches[file.id.batch] }
    private var favoriteTitle: String {
        file.labels.favorite ? tr("取消收藏", "Remove Favorite") : tr("收藏", "Add Favorite")
    }
    private var favoriteIcon: String { file.labels.favorite ? "star.fill" : "star" }
    private var page: Int? {
        if case .body(_, let page) = hit.match { return page }
        return nil
    }

    var body: some View {
        HStack(alignment: grid ? .top : .center, spacing: 4) {
            Button {
                if file.url.pathExtension.lowercased() == "docx" {
                    library.preview = hit
                    library.change(file.id, .opened(Date()))
                } else if file.url.isPDF {
                    library.preview = hit
                } else if QLPreviewController.canPreview(file.url as NSURL) {
                    library.quick = file.url
                    library.change(file.id, .opened(Date()))
                } else {
                    library.error = tr("无法预览此格式。请长按文件来分享或处理。",
                                       "Preview unavailable. Touch and hold the file to share or process it.")
                }
            } label: {
                let layout = grid ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    LibraryThumbnail(url: file.url, index: (page ?? 1) - 1)
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library-open-" + file.id.name)
            Button {
                library.change(file.id, .toggleFavorite)
            } label: {
                Image(systemName: favoriteIcon)
                    .foregroundStyle(file.labels.favorite ? Color.orange : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(favoriteTitle + " " + file.id.name)
        }
        .contextMenu { actions }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: file.id.name)
                .font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle)
            Group {
                if recent, let date = file.labels.lastOpened {
                    Text(tr("打开于 ", "Opened ") + date.formatted(date: .numeric, time: .shortened))
                }
                Text(file.operation + " · " + file.saved.formatted(date: .numeric, time: .shortened))
                if comparing || (batch?.names.count ?? 0) > 1 {
                    let code = String(file.id.batch.uuidString.prefix(8))
                    let count = batch?.names.count ?? 1
                    Text(tr("批次 \(code) · \(count) 份", "Batch \(code) · \(count)"))
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if !file.labels.tags.isEmpty {
                Label(file.labels.tags.joined(separator: " · "), systemImage: "tag")
                    .lineLimit(2).font(.caption).foregroundStyle(.tint)
            }
            if phase == .active, case .body(let excerpt, let page) = hit.match {
                let source = page.map { tr("第 \($0) 页", "Page \($0)") } ?? tr("正文", "Text")
                Text(verbatim: source + " · " + excerpt)
                    .font(.footnote).lineLimit(3).privacySensitive()
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button(favoriteTitle, systemImage: favoriteIcon) { library.change(file.id, .toggleFavorite) }
        Button(tr("编辑标签", "Edit Tags"), systemImage: "tag") { library.editing = file }
        if file.labels.lastOpened != nil {
            Button(tr("从最近打开移除", "Remove from Recents"), systemImage: "clock.badge.xmark") {
                library.change(file.id, .forget)
            }
        }
        ShareLink(item: file.url)
        Menu {
            tools(for: [file.url])
        } label: {
            Label(tr("处理此文件", "Process This File"), systemImage: "wand.and.stars")
        }
        if let batch, batch.names.count > 1 {
            Menu {
                Button(tr("查看与分享整批", "View and Share Batch"), systemImage: "square.stack") {
                    library.viewing = batch
                }
                Divider()
                tools(for: batch.files)
                Divider()
                Button(tr("删除整批副本", "Delete Entire Batch"), systemImage: "trash", role: .destructive) {
                    library.removal = .batch(batch)
                }
            } label: {
                Label(tr("整批 \(batch.names.count) 份", "Batch of \(batch.names.count)"), systemImage: "square.stack.3d.up")
            }
        }
        Divider()
        Button(tr("删除此副本", "Delete This Copy"), systemImage: "trash", role: .destructive) {
            library.removal = .file(file)
        }
    }

    private func tools(for urls: [URL]) -> some View {
        ForEach(DocumentTool.allCases.filter { tool in
            tool != .store && urls.allSatisfy { tool.accepts($0) }
        }) { tool in
            Button(tool.name, systemImage: tool.symbol) {
                library.selection = DocumentLaunch(tool: tool, files: urls)
            }
        }
    }
}

struct LibraryTagEditor: View {
    @Environment(DocumentLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let file: LibraryFile
    @State private var selection: [String]
    @State private var draft = ""
    @State private var saving = false
    @State private var error: String?

    init(file: LibraryFile) {
        self.file = file
        _selection = State(initialValue: file.labels.tags)
    }

    private var proposed: [String] { LibraryLabels.unique(selection + [draft]) }
    private var valid: Bool { LibraryLabels.valid(proposed) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(tr("新标签", "New Tag"), text: $draft)
                            .submitLabel(.done)
                            .onSubmit { if valid { add() } }
                        Button(tr("添加", "Add")) { add() }
                            .buttonStyle(.borderless)
                            .disabled(!valid || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text(verbatim: file.id.name)
                } footer: {
                    Text(tr("每份副本最多 12 个标签，每个最多 32 个字符。保存时会一并添加输入框里的标签。",
                            "Up to 12 tags per copy and 32 characters per tag. Saving includes the typed tag."))
                        .foregroundStyle(valid ? Color.secondary : Color.red)
                }
                Section(tr("点按选择或取消", "Tap to Select or Deselect")) {
                    ForEach(LibraryLabels.unique(library.tags + selection), id: \.self) { tag in
                        let key = LibraryLabels.key(tag)
                        let chosen = selection.contains { LibraryLabels.key($0) == key }
                        Button {
                            if chosen { selection.removeAll { LibraryLabels.key($0) == key } }
                            else { selection.append(tag) }
                        } label: {
                            HStack {
                                Text(verbatim: tag).foregroundStyle(.primary)
                                Spacer()
                                if chosen { Image(systemName: "checkmark") }
                            }
                        }
                        .disabled(!chosen && selection.count >= LibraryLabels.countLimit)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            }
            .navigationTitle(tr("编辑标签", "Edit Tags"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存", "Save")) { save() }.disabled(!valid)
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .problem($error)
        }
    }

    private func add() {
        selection = proposed
        draft = ""
    }

    private func save() {
        let tags = proposed
        saving = true
        Task {
            defer { saving = false }
            do {
                try await Repository.shared.update(file.id, .tags(tags))
                await library.reload()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
