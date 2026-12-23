import SwiftUI
import Photos

struct LinkDownloadView: View {
    @StateObject private var session = LinkSession()
    @State private var text = ""
    @State private var sharing = false
    @State private var confirmReset = false
    @FocusState private var editing: Bool

    var body: some View {
        List {
            if session.busy {
                progress
            } else if session.items.isEmpty {
                composer
            }
            if let message = session.message {
                Section {
                    Text(verbatim: message).foregroundStyle(.secondary)
                        .accessibilityIdentifier("link-message")
                }
            }
            if !session.items.isEmpty {
                if !session.files.isEmpty && !session.busy { exports }
                choices
            }
        }
        .navigationTitle("链接下载")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
            if !session.items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("更换链接") {
                        if session.files.isEmpty { reset() }
                        else { confirmReset = true }
                    }
                    .disabled(session.busy)
                    .accessibilityIdentifier("link-reset")
                    .confirmationDialog("更换后会移除本页的临时文件。已导出或存入相册的副本会保留。",
                                        isPresented: $confirmReset, titleVisibility: .visible) {
                        Button("更换链接", role: .destructive) { reset() }
                        Button("取消", role: .cancel) {}
                    }
                }
            }
        }
        .sheet(isPresented: $sharing) { MediaShare(files: session.files.map(\.url)) }
        .onDisappear { session.cancel() }
    }

    private func reset() {
        session.clear()
        text = ""
    }

    private var composer: some View {
        Section {
            TextField("输入链接或粘贴整段分享文案", text: $text, axis: .vertical)
                .lineLimit(3...7)
                .focused($editing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("link-input")
            HStack {
                PasteButton(payloadType: String.self) { strings in
                    text = strings.joined(separator: "\n")
                    editing = false
                }
                .accessibilityIdentifier("link-paste")
                Spacer()
                if !text.isEmpty {
                    Button("清空") { text = "" }.buttonStyle(.borderless)
                }
            }
            Text("仅下载你有权保存的公开内容，无需登录。解析会访问来源网站，X 帖子会通过 FxTwitter 查询公开帖子编号。")
                .font(.footnote).foregroundStyle(.secondary)
            Button {
                editing = false
                session.resolve(text)
            } label: {
                Label("解析并下载", systemImage: "link").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("link-resolve")
        } header: {
            Text("公开图片与视频")
        } footer: {
            Text("只读取第一条链接。单个文件直接下载，多项可勾选。每个文件最多 512 MB，请留意流量。")
        }
    }

    private var progress: some View {
        Section {
            if let progress = session.transferProgress {
                Text("正在下载 · 第 \(min(session.finished + 1, session.total)) / \(session.total) 项")
                    .monospacedDigit()
                ProgressView(progress)
            } else if session.total > 0 {
                ProgressView(value: Double(session.finished), total: Double(session.total)) {
                    Text("\(session.status) · \(session.finished) / \(session.total)")
                        .monospacedDigit()
                }
            } else {
                ProgressView(session.status)
            }
            Button("取消", role: .cancel) { session.cancel() }
                .accessibilityIdentifier("link-cancel")
        }
    }

    private var exports: some View {
        Section {
            MediaSuccessLabel("已下载 \(session.files.count) 个文件")
            Button { sharing = true } label: {
                Label("存储到文件或分享全部", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("link-share")
            if session.unsavedCount > 0 {
                Button { session.addToPhotos() } label: {
                    Label("存入相册（\(session.unsavedCount)）", systemImage: "photo.badge.plus")
                }
                .accessibilityIdentifier("link-photos")
            }
            if session.savedCount > 0 {
                Text("已存入相册 \(session.savedCount) 个").font(.subheadline).foregroundStyle(.secondary)
            }
        } footer: {
            Text("离开前请保存需要的文件。已下载的项目也可单独分享。")
        }
    }

    private var choices: some View {
        Section {
            if session.remaining > 0 && !session.busy {
                HStack {
                    Text("已选 \(session.selectedCount) / \(session.remaining)").monospacedDigit()
                    Spacer()
                    Button(session.selectedCount == session.remaining ? "取消全选" : "全选") {
                        session.selectAll()
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("link-select-all")
                }
                Button { session.download() } label: {
                    Label("下载所选", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.selectedCount == 0)
                .accessibilityIdentifier("link-download")
            }
            ForEach(session.items) { item in
                if let file = item.file {
                    ShareLink(item: file.url) {
                        row(item, icon: "square.and.arrow.up")
                    }
                    .accessibilityHint("单独分享这个文件")
                    .disabled(session.busy)
                } else {
                    Button { session.toggle(item.id) } label: {
                        row(item, icon: item.selected ? "checkmark.circle.fill" : "circle")
                    }
                    .disabled(session.busy)
                    .accessibilityValue(item.selected ? "已选" : "未选")
                    .accessibilityIdentifier("link-item-\(item.id)")
                }
            }
        } header: {
            Text("解析到 \(session.items.count) 项")
        } footer: {
            if session.remaining > 0 {
                Text("下载会消耗流量，请保持页面打开。取消后仍可导出已完成的文件。")
            }
        }
    }

    private func row(_ item: DownloadChoice, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.video ? "film" : "photo")
                .font(.title3).frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.video ? "视频 \(item.id)" : "图片 \(item.id)").foregroundStyle(.primary)
                if let file = item.file {
                    Text(item.saved ? "\(file.size) · 已存入相册" : "\(file.size) · 已下载")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let host = item.link.url.host {
                    Text(verbatim: host).font(.caption).foregroundStyle(.secondary)
                }
                if let issue = item.issue {
                    Text(verbatim: issue).font(.footnote).foregroundStyle(.red)
                }
            }
            Spacer()
            Image(systemName: icon).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
    }
}

private struct DownloadChoice: Identifiable {
    let id: Int
    let link: MediaLink
    var selected: Bool
    var issue: String?
    var file: MediaFile?
    // Retain the batch while at least one of its files is still shown.
    var folder: MediaFolder?
    var saved = false

    var video: Bool {
        switch link.kind {
        case .video: return true
        case .image: return false
        }
    }
}

@MainActor
private final class LinkSession: ObservableObject {
    @Published private(set) var items: [DownloadChoice] = []
    @Published private(set) var message: String?
    @Published private(set) var status = ""
    @Published private(set) var finished = 0
    @Published private(set) var total = 0
    @Published private(set) var transferProgress: Progress?
    private var work: Task<Void, Never>?

    var busy: Bool { !status.isEmpty }
    var files: [MediaFile] { items.compactMap(\.file) }
    var savedCount: Int { items.filter(\.saved).count }
    var unsavedCount: Int { files.count - savedCount }
    var remaining: Int { items.count - files.count }
    var selectedCount: Int { items.filter(\.selected).count }

    func clear() {
        guard !busy else { return }
        items = []
        message = nil
    }

    func toggle(_ id: Int) {
        guard !busy, let index = items.firstIndex(where: { $0.id == id }), items[index].file == nil else { return }
        items[index].selected.toggle()
    }

    func selectAll() {
        guard !busy else { return }
        let select = selectedCount != remaining
        for index in items.indices where items[index].file == nil {
            items[index].selected = select
        }
    }

    func resolve(_ text: String) {
        begin("正在解析链接…") { [self] in
            let links = try await MediaResolver.resolve(text)
            try Task.checkCancellation()
            guard !links.isEmpty else { throw MediaFailure("未找到可下载的公开图片或视频，请检查链接。") }
            items = links.enumerated().map { index, link in
                DownloadChoice(id: index + 1, link: link, selected: links.count == 1)
            }
            if links.count == 1 {
                try await fetchSelected([0])
            }
        }
    }

    func download() {
        let chosen = items.indices.filter { items[$0].selected && items[$0].file == nil }
        guard !chosen.isEmpty else { return }
        begin("正在下载", total: chosen.count) { [self] in
            try await fetchSelected(chosen)
        }
    }

    private func fetchSelected(_ chosen: [Int]) async throws {
        status = "正在下载"
        total = chosen.count
        let folder = try MediaFolder()
        for index in chosen {
            try Task.checkCancellation()
            items[index].issue = nil
            do {
                let progress = Progress(totalUnitCount: -1)
                progress.kind = .file
                transferProgress = progress
                defer { transferProgress = nil }
                let url = try await MediaResolver.download(items[index].link, to: folder.url, index: items[index].id, progress: progress)
                items[index].file = try MediaFile(url)
                items[index].folder = folder
                items[index].selected = false
            } catch {
                try Task.checkCancellation()
                items[index].issue = "下载失败。\(error.localizedDescription)"
            }
            finished += 1
        }
        if selectedCount > 0 { message = "有 \(selectedCount) 项下载失败，已保留选择，可重试。" }
    }

    func addToPhotos() {
        let pending = items.indices.filter { items[$0].file != nil && !items[$0].saved }
        guard !pending.isEmpty else { return }
        begin("正在存入相册", total: pending.count) { [self] in
            let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard permission == .authorized || permission == .limited else {
                throw MediaFailure("未获相册添加权限，可在系统设置中允许，或改用“存储到文件”。")
            }
            for index in pending {
                try Task.checkCancellation()
                guard let file = items[index].file else { continue }
                let type: PHAssetResourceType = items[index].video ? .video : .photo
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetCreationRequest.forAsset().addResource(with: type, fileURL: file.url, options: nil)
                    }
                    items[index].saved = true
                    items[index].issue = nil
                } catch {
                    try Task.checkCancellation()
                    items[index].issue = "未能存入相册。\(error.localizedDescription)"
                }
                finished += 1
            }
            if unsavedCount > 0 { message = "有 \(unsavedCount) 项未能存入相册，可存储到文件。" }
        }
    }

    private func begin(_ label: String, total: Int = 0, operation: @MainActor @escaping () async throws -> Void) {
        guard !busy else { return }
        status = label
        message = nil
        finished = 0
        self.total = total
        work = Task {
            defer {
                status = ""
                work = nil
            }
            do {
                try Task.checkCancellation()
                try await operation()
            } catch {
                message = Task.isCancelled ? "已取消。" : error.localizedDescription
            }
        }
    }

    func cancel() { work?.cancel() }
}
