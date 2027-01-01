import QuickLook
import SwiftUI

enum LibraryDestination: Hashable {
    case all, search, duplicates, tags, favorites, recent, history
}

struct LocalCopiesView: View {
    @Environment(\.scenePhase) private var phase
    @State private var library = DocumentLibrary()
    @AppStorage("library.rememberSearches") private var rememberSearches = false
    @State private var query = ""
    @State private var search = LibraryJob<LibrarySearch.Report>()
    @State private var scope = LibrarySearch.Scope.all
    @State private var filter: LibraryFile.Filter
    @State private var tag: String?
    @State private var searching: Bool
    @State private var comparing: Bool
    @State private var choosingTag: Bool
    @State private var showingHistory: Bool
    @State private var showingTrash = false
    @State private var grid = false
    private enum ClearScope: Equatable { case all, recent }
    @State private var checking: ClearScope?
    @State private var clearHistory: LibraryStorage.Copy?
    @State private var loaded = false
    #if STANDALONE
    @State private var inboxProblems = [InboxProblem]()
    @State private var discarding: InboxProblem?
    @State private var receiving = false
    #endif

    init(startingAt destination: LibraryDestination = .all) {
        _filter = State(initialValue: destination == .favorites ? .favorites : destination == .recent ? .recent : .all)
        _searching = State(initialValue: destination == .search)
        _comparing = State(initialValue: destination == .duplicates)
        _choosingTag = State(initialValue: destination == .tags)
        _showingHistory = State(initialValue: destination == .history)
    }

    var body: some View {
        @Bindable var library = library
        Group {
            if !loaded {
                ProgressView()
            } else if comparing {
                LibraryDuplicateList()
            } else {
                browser
            }
        }
        .navigationTitle(comparing ? tr("重复文件", "Duplicate Files") : tr("本地副本", "Local Copies"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(comparing)
        .lockNavigationPop(comparing)
        .toolbar {
            if comparing {
                ToolbarItem(placement: .topBarLeading) {
                    Button { comparing = false } label: {
                        Image(systemName: "chevron.backward").font(.body.weight(.semibold))
                    }
                    .accessibilityLabel(tr("返回本地副本", "Back to Local Copies"))
                    .accessibilityIdentifier("workspace-back")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if comparing {
                    Button(tr("完成", "Done")) { comparing = false }
                } else {
                    Button(tr("导入", "Import"), systemImage: "plus") { library.selection = DocumentLaunch(tool: .store) }
                        .accessibilityIdentifier("library-import")
                    if !library.files.isEmpty {
                        Button(role: .destructive) { checking = .all } label: {
                            Image(systemName: "trash")
                        }
                        .tint(.red)
                        .accessibilityLabel(tr("清除本地副本和签名", "Clear Copies and Signatures"))
                        .accessibilityIdentifier("library-trash")
                    }
                    options
                }
            }
        }
        .sheet(item: $library.selection) { request in Composer(launch: request).environment(library) }
        .sheet(item: $library.viewing) { batch in LibraryBatchPreview(batch: batch) }
        .sheet(item: $library.preview) { hit in
            if hit.file.url.pathExtension.lowercased() == "docx" {
                WordFullscreen(url: hit.file.url)
            } else {
                LibraryPDFPreview(hit: hit)
            }
        }
        .quickLookPreview($library.quick)
        .sheet(item: $library.editing) { file in LibraryTagEditor(file: file) }
        .sheet(isPresented: $choosingTag) { tagPicker }
        .sheet(isPresented: $showingHistory) { history }
        .sheet(isPresented: $showingTrash, onDismiss: { Task { await library.reload() } }) { LibraryTrashView() }
        .alert(
            library.removal?.title ?? "", isPresented: Binding(
                get: { library.removal != nil }, set: { if !$0 { library.removal = nil } }
            ), presenting: library.removal
        ) { target in
            if target.canMoveToTrash {
                Button(tr("移到回收站", "Move to Trash")) { library.erase(target, permanently: false) }
            }
            if case .recent(let checked) = target {
                Button(tr("清空最近打开", "Clear Recents"), role: .destructive) { library.clearRecent(confirmed: checked) }
            } else {
                Button(tr("永久删除", "Delete Permanently"), role: .destructive) { library.erase(target, permanently: true) }
            }
            Button(tr("取消", "Cancel"), role: .cancel) {}
        } message: { target in
            if target.canMoveToTrash {
                Text(tr("移到回收站后仍占用本机空间，可从“更多”中的“回收站”恢复。永久删除无法撤销。",
                        "Trashed copies still use space. Restore them in More → Trash. Permanent deletion cannot be undone."))
            }
        }
        .disabled(checking != nil)
        .overlay {
            if checking != nil {
                HStack {
                    ProgressView(tr("正在检查本地副本", "Checking Local Copies"))
                    Button(tr("取消", "Cancel"), role: .cancel) { checking = nil }
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .task(id: checking) {
            guard let scope = checking else { return }
            defer { if checking == scope { checking = nil } }
            do {
                let checked = try await Repository.shared.clearance(includingSignatures: scope == .all)
                guard !Task.isCancelled, checking == scope, library.removal == nil else { return }
                library.removal = scope == .all ? .all(checked) : .recent(checked)
            } catch is CancellationError { return }
            catch { library.error = error.localizedDescription }
        }
        .problem($library.error)
        .environment(library)
        .task(id: phase) {
            guard phase == .active else { return }
            #if STANDALONE
            await checkInbox()
            #else
            await library.reload()
            #endif
            loaded = true
        }
        .onChange(of: library.tags) {
            if let tag, !library.tags.contains(where: { LibraryLabels.key($0) == LibraryLabels.key(tag) }) {
                self.tag = nil
            }
        }
    }

    #if STANDALONE
    @MainActor private func checkInbox(discarding batch: InboxProblem? = nil) async {
        receiving = true
        defer { receiving = false }
        do {
            let issues = try await Repository.shared.receive(discarding: batch)
            guard !Task.isCancelled else { return }
            if let batch {
                inboxProblems.removeAll { $0.id == batch.id }
                inboxProblems.append(contentsOf: issues)
            } else {
                inboxProblems = issues
            }
        } catch is CancellationError { return }
        catch { library.error = error.localizedDescription }
        await library.reload()
    }

    @ViewBuilder private var inbox: some View {
        if !inboxProblems.isEmpty {
            Section {
                ForEach(inboxProblems) { batch in
                    VStack(alignment: .leading, spacing: 6) {
                        Label(batch.title, systemImage: "exclamationmark.triangle").font(.headline)
                        if let detail = batch.detail { Text(verbatim: detail).font(.caption) }
                        Text(batch.message).font(.footnote).foregroundStyle(.secondary)
                        if batch.canDiscard {
                            Button(tr("删除这批待接收副本", "Delete Pending Batch"), role: .destructive) {
                                discarding = batch
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Button(tr("重试接收", "Retry Receiving"), systemImage: "arrow.clockwise") {
                    Task { await checkInbox() }
                }
            } header: {
                Text(tr("分享收件箱", "Shared Inbox"))
            }
            .disabled(receiving)
            .alert(
                discarding?.title ?? "", isPresented: Binding(
                    get: { discarding != nil }, set: { if !$0 { discarding = nil } }
                ), presenting: discarding
            ) { batch in
                Button(tr("删除这批待接收副本", "Delete Pending Batch"), role: .destructive) {
                    Task { await checkInbox(discarding: batch) }
                }
                Button(tr("取消", "Cancel"), role: .cancel) {}
            } message: { batch in
                Text((batch.detail ?? "") + "\n" + tr(
                    "本批中的所有待接收副本都会永久删除，包括可读的文件。不会删除原件、其他批次或已入库的文件。",
                    "Permanently delete all pending copies in this batch, including readable files. Originals, other batches and saved files are unaffected."))
            }
        }
    }
    #endif

    private var options: some View {
        Menu {
            Button(grid ? tr("列表", "List") : tr("网格", "Grid"),
                   systemImage: grid ? "list.bullet" : "square.grid.2x2") { grid.toggle() }
            Button(tr("回收站", "Trash"), systemImage: "trash") { showingTrash = true }
                .accessibilityIdentifier("library-open-trash")
            Divider()
            // Activity may remain only in Trash, including after a partial write.
            Button(tr("清空最近打开", "Clear Recents"), systemImage: "clock.badge.xmark") { checking = .recent }
            Button(tr("清除本地副本和签名", "Clear Copies and Signatures"), systemImage: "trash", role: .destructive) {
                checking = .all
            }
        } label: { Label(tr("更多", "More"), systemImage: "ellipsis.circle") }
        .accessibilityIdentifier("library-options")
    }

    private var browser: some View {
        let files = LibraryFile.filtered(library.files, by: filter, tag: tag)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return List {
            #if STANDALONE
            inbox
            #endif
            filters
            if term.isEmpty && !searching && filter == .all && tag == nil {
                Section(tr("副本整理", "Organize Copies")) {
                    Button { library.selection = DocumentLaunch(tool: .rename) } label: {
                        shortcutRow(DocumentTool.rename.name, detail: shortcutDetail(for: .rename),
                                    symbol: DocumentTool.rename.symbol, category: shortcutCategory(for: .rename))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("document-" + DocumentTool.rename.rawValue)
                    Button { comparing = true } label: {
                        shortcutRow(tr("查找重复文件", "Find Duplicates"),
                                    detail: tr("逐份校验内容", "Verify contents"),
                                    symbol: "doc.on.doc", category: .green)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library-duplicates")
                }
            }
            if library.files.isEmpty {
                ContentUnavailableView {
                    Label(tr("还没有副本", "No Local Copies"), systemImage: "folder")
                } description: {
                    Text(tr("点右上角导入，或在处理后选择保存副本。", "Import a file or save a copy after processing."))
                } actions: {
                    Button(tr("查看回收站", "View Trash")) { showingTrash = true }
                }
            } else if files.isEmpty {
                ContentUnavailableView(tr("此范围内没有文件", "No Files in This View"), systemImage: "line.3.horizontal.decrease.circle",
                    description: Text(tr("长按文件即可收藏或添加标签。打开文件后会出现在最近打开中。",
                                         "Touch and hold a file to add tags or mark it as a favorite. Preview a file to add it to Recents.")))
            } else if term.isEmpty {
                Section {
                    LibraryRows(hits: files.map { LibrarySearch.Hit(file: $0, match: .name) },
                                grid: grid, recent: filter == .recent)
                } header: {
                    Text((filter == .recent ? tr("最近打开", "Recently Opened") : tr("处理记录", "Processing History"))
                         + " · \(files.count)")
                }
            } else {
                LibrarySearchResults(job: search, scope: scope, grid: grid, recent: filter == .recent)
            }
        }
        .scrollContentBackground(.hidden)
        .background(ToolboxBackdrop())
        .searchable(text: $query, isPresented: $searching, prompt: tr("文件名、标签、处理记录或正文", "Name, tag, history or text"))
        .searchScopes($scope) {
            Text(tr("全部", "All")).tag(LibrarySearch.Scope.all)
            Text(tr("文件与记录", "Details")).tag(LibrarySearch.Scope.details)
            Text(tr("正文", "Text")).tag(LibrarySearch.Scope.contents)
        }
        .task(id: SearchKey(term: term, scope: scope, files: term.isEmpty ? [] : files.map(\.id),
                            fileRevision: library.fileRevision, tagRevision: library.tagRevision, attempt: search.attempt)) {
            let selected = scope
            await search.run(count: term.isEmpty ? 0 : files.count) { progress in
                try await Task.sleep(for: .milliseconds(250))
                return try await LibraryReader.shared.search(files, query: term, scope: selected, progress: progress)
            }
        }
        .onSubmit(of: .search) {
            if rememberSearches, !term.isEmpty { library.changeHistory(.submit(term)) }
        }
    }

    private struct SearchKey: Equatable {
        let term: String
        let scope: LibrarySearch.Scope
        let files: [LibraryFile.ID]
        let fileRevision: Int
        let tagRevision: Int
        let attempt: Int
    }

    private var filters: some View {
        Section {
            Picker(tr("筛选本地副本", "Filter Local Copies"), selection: $filter) {
                Text(tr("全部", "All")).tag(LibraryFile.Filter.all)
                Text(tr("收藏", "Favorites")).tag(LibraryFile.Filter.favorites)
                Text(tr("最近打开", "Recent")).tag(LibraryFile.Filter.recent)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("library-filter")
            HStack {
                Button { choosingTag = true } label: {
                    Label(tag ?? tr("所有标签", "All Tags"), systemImage: "tag")
                }
                .accessibilityIdentifier("library-tags")
                if tag != nil {
                    Button { tag = nil } label: { Label(tr("取消标签筛选", "Clear Tag"), systemImage: "xmark.circle.fill") }
                        .labelStyle(.iconOnly)
                }
                Spacer()
                Button { showingHistory = true } label: {
                    Label(tr("搜索历史", "Search History"),
                          systemImage: library.historyIssue == nil ? "clock.arrow.circlepath" : "exclamationmark.triangle")
                }.accessibilityIdentifier("library-history")
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
        } footer: {
            if searching || !query.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("只搜索当前筛选的副本。可按处理名称和保存日期（年-月-日）查找。正文按需读取，不保存索引。",
                            "Searches the filtered copies, including operation and saved date (YYYY-MM-DD). Text is read on demand without a stored index."))
                    Text(rememberSearches
                         ? tr("已开启搜索历史，按键盘“搜索”会保存关键词。", "History is on. Submitting a search saves the term.")
                         : tr("不记录关键词。可在“搜索历史”中开启。", "Searches are not saved. Enable this in Search History."))
                }
            }
        }
    }

    private var tagPicker: some View {
        NavigationStack {
            List {
                Button(tr("所有标签", "All Tags")) { tag = nil; choosingTag = false }
                ForEach(library.tags, id: \.self) { value in
                    Button {
                        tag = value
                        choosingTag = false
                    } label: {
                        HStack {
                            Text(value).foregroundStyle(.primary)
                            Spacer()
                            if let tag, LibraryLabels.key(tag) == LibraryLabels.key(value) { Image(systemName: "checkmark") }
                        }
                    }
                }
                Text(tr("长按文件，选择“编辑标签”来添加或移除标签。", "Touch and hold a file and choose Edit Tags to add or remove tags."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(tr("按标签筛选", "Filter by Tag"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("完成", "Done")) { choosingTag = false } }
        }
    }

    private var history: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(tr("记住提交的搜索词", "Remember Submitted Searches"), isOn: $rememberSearches)
                        .accessibilityIdentifier("library-remember-searches")
                } footer: {
                    Text(tr("默认关闭。开启后仅在本机保留最近 12 条按键盘“搜索”提交的关键词。关闭后不再新增，已有记录可手动清除。",
                            "Off by default. When on, the last 12 submitted terms are saved on this device. Turn it off to stop recording. You can clear saved terms below."))
                }
                Section {
                    ForEach(library.history.terms, id: \.self) { term in
                        Button {
                            query = term
                            searching = true
                            showingHistory = false
                        } label: { Label(term, systemImage: "magnifyingglass") }
                        .swipeActions {
                            Button(tr("移除", "Remove"), role: .destructive) { library.changeHistory(.remove(term)) }
                        }
                    }
                    if let issue = library.historyIssue {
                        Label(issue, systemImage: "exclamationmark.triangle").font(.footnote)
                        Button(tr("重新读取", "Retry Reading")) { Task { await library.refreshHistory() } }
                    } else if library.history.terms.isEmpty {
                        Text(tr("尚未提交过搜索。", "No submitted searches.")).foregroundStyle(.secondary)
                    }
                    if library.historyIssue != nil || !library.history.terms.isEmpty {
                        Button(tr("清除搜索历史", "Clear Search History"), role: .destructive) {
                            Task {
                                do {
                                    let checked = try await Repository.shared.historyConfirmation()
                                    if showingHistory { clearHistory = checked }
                                } catch { await library.refreshHistory() }
                            }
                        }
                    }
                } footer: {
                    if !library.history.terms.isEmpty {
                        Text(tr("点按可在当前范围内再次搜索，左滑可移除单条记录。",
                                "Tap to search the current view or swipe to remove a term."))
                    }
                }
            }
            .privacySensitive()
            .navigationTitle(tr("搜索历史", "Search History"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("完成", "Done")) { showingHistory = false } }
            .task { await library.refreshHistory() }
            .alert(tr("永久清除本机保存的所有搜索词？", "Permanently clear all saved search terms on this device?"),
                   isPresented: Binding(get: { clearHistory != nil }, set: { if !$0 { clearHistory = nil } }),
                   presenting: clearHistory) { checked in
                Button(tr("清除搜索历史", "Clear Search History"), role: .destructive) {
                    library.changeHistory(.clear, confirmed: checked)
                }
                Button(tr("取消", "Cancel"), role: .cancel) {}
            } message: { _ in
                Text(tr("本地副本、标签与最近打开记录都会保留。",
                        "Local copies, tags and recent activity will be kept."))
            }
        }
    }

    private func shortcutRow(_ title: String, detail: String, symbol: String, category: ToolboxCategory) -> some View {
        HStack(spacing: 14) {
            CategoryIcon(symbol: symbol, category: category)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Color.toolboxDetail)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func shortcutDetail(for tool: DocumentTool) -> String {
        switch tool {
        case .rename: return tr("前缀与起始序号", "Prefix and start number")
        case .zip: return tr("创建压缩包", "Create ZIP archive")
        case .unzip: return tr("解压为本地副本", "Extract to local copies")
        default: return ""
        }
    }

    private func shortcutCategory(for tool: DocumentTool) -> ToolboxCategory {
        switch tool {
        case .rename: return .orange
        case .zip: return .blue
        case .unzip: return .indigo
        default: return .green
        }
    }
}

private struct LibraryTrashView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var records: [DocumentRecord]?
    @State private var unreadable = 0
    @State private var removing: DocumentRecord?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(tr("副本保留到恢复或永久删除为止，不会自动清理。单独移出的副本会恢复为独立批次。清除全部本地副本也会清空回收站。",
                            "Copies stay here until restored or permanently deleted. A copy removed separately returns as its own batch. Clearing all local copies also empties Trash."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if unreadable > 0 {
                        Label(tr("有 \(unreadable) 批副本暂时无法读取。请解锁设备、检查空间后重试。",
                                 "Could not read \(unreadable) batches. Unlock your device, check free space and retry."),
                              systemImage: "exclamationmark.triangle")
                    }
                    if records == nil || unreadable > 0 {
                        if working { ProgressView() }
                        else { Button(tr("重试", "Retry")) { Task { await refresh() } } }
                    }
                }
                if let records {
                    if records.isEmpty && unreadable == 0 {
                        ContentUnavailableView(tr("回收站为空", "Trash Is Empty"), systemImage: "trash")
                    }
                    ForEach(records) { batch in
                        Section {
                            if batch.names.count > 1 {
                                DisclosureGroup(tr("整批 \(batch.names.count) 份", "Batch of \(batch.names.count)")) {
                                    ForEach(batch.names, id: \.self) { Text(verbatim: $0) }
                                }
                            } else {
                                Text(verbatim: batch.names.first ?? "")
                            }
                            HStack {
                                Button(tr("恢复", "Restore"), systemImage: "arrow.uturn.backward") {
                                    Task { await refresh { try await Repository.shared.restore(batch) } }
                                }
                                .accessibilityIdentifier("library-restore-" + batch.id.uuidString)
                                Spacer()
                                Button(tr("永久删除", "Delete Permanently"), role: .destructive) { removing = batch }
                            }
                            .buttonStyle(.borderless)
                        } header: {
                            let saved = batch.date.formatted(date: .abbreviated, time: .shortened)
                            Text(tr("原保存于 ", "Saved ") + saved + " · " + batch.id.uuidString.prefix(8))
                        }
                    }
                }
            }
            .privacySensitive()
            .refreshable { await refresh() }
            .navigationTitle(tr("回收站", "Trash"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("完成", "Done")) { dismiss() } }
            .disabled(working)
            .interactiveDismissDisabled(working)
            .task(id: phase) { if phase == .active { await refresh() } }
            .alert(tr("永久删除后无法恢复", "Permanent deletion cannot be undone"), isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), presenting: removing) { batch in
                Button(tr("永久删除", "Delete Permanently"), role: .destructive) {
                    Task { await refresh { try await Repository.shared.remove(batch, inTrash: true) } }
                }
                Button(tr("取消", "Cancel"), role: .cancel) {}
            } message: { batch in
                let name = batch.names.first ?? ""
                Text(batch.names.count == 1 ? name : tr("删除“\(name)”所在批次的全部 \(batch.names.count) 份副本？",
                                                        "Delete all \(batch.names.count) copies in the batch containing “\(name)”?"))
            }
            .problem($error)
        }
    }

    @MainActor private func refresh(_ action: () async throws -> Void = {}) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do { try await action() } catch { self.error = error.localizedDescription }
        do {
            let result = try await Repository.shared.inventory(inTrash: true)
            records = result.records
            unreadable = result.unreadable
        } catch is CancellationError { return }
        catch {
            records = nil
            self.error = error.localizedDescription
        }
    }
}

extension DocumentTool {
    func accepts(_ file: URL) -> Bool {
        importFormat.accepts(file)
    }
}
