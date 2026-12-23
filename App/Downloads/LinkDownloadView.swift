import SwiftUI
import Photos

struct LinkDownloadView: View {
    @StateObject private var session = LinkSession()
    @State private var text = ""
    @State private var sharing = false
    @State private var confirmReset = false
    @FocusState private var editing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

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
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("link-message")
                }
                .listRowBackground(Color.toolboxSurface)
            }
            if !session.items.isEmpty {
                if !session.files.isEmpty && !session.busy { exports }
                choices
            } else if !session.busy {
                limits
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
        .contentMargins(.top, 8, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 54)
        .toolboxList()
        .tint(Color.toolboxTint)
        .navigationTitle("链接下载")
        .navigationBarTitleDisplayMode(.large)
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
        .sheet(isPresented: $sharing) { MediaShare(files: session.shareURLs) }
        .onDisappear { session.cancel() }
    }

    private func reset() {
        session.clear()
        text = ""
    }

    private var composer: some View {
        Section {
            Panel {
                inputHeader
                inputField
                Text("只解析首条链接，单项直接下载，多项可选。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                downloadButton("解析并下载", enabled: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    editing = false
                    session.resolve(text)
                }
                .accessibilityIdentifier("link-resolve")
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        } footer: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "hand.raised").accessibilityHidden(true)
                Text("仅下载有权保存的公开内容，无需登录。解析会访问来源网站，X 帖子会通过 FxTwitter 查询公开帖子编号。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
        }
    }

    private var inputHeader: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Label {
                Text("分享链接").font(.headline)
            } icon: {
                Image(systemName: "link").foregroundStyle(Color.toolboxTint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PasteButton(payloadType: String.self) { strings in
                text = strings.joined(separator: "\n")
                editing = false
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .frame(minHeight: 44)
            .accessibilityIdentifier("link-paste")
        }
    }

    private var inputField: some View {
        HStack(alignment: .top, spacing: 0) {
            TextField("输入网址或粘贴完整分享文案", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(4...8)
                .focused($editing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.vertical, 14)
                .padding(.leading, 14)
                .padding(.trailing, text.isEmpty ? 14 : 0)
                .accessibilityIdentifier("link-input")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Label("清空", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("link-clear")
            }
        }
        .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var limits: some View {
        Section {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 12) {
                    Text("支持公开图片和视频。X 动图会保留 MP4 原件，也可以另存为 GIF。")
                    Text("M3U8 仅支持公开、未加密的点播，最多 3000 个分片。暂不支持直播、音画分离、不连续的分片或按字节范围读取。")
                    Text("TS 文件仅可存储到“文件”或分享。")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary).frame(width: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("下载范围与限制")
                        Text("单个文件最多 512 MB，请留意流量。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 5)
            }
            .accessibilityIdentifier("link-limits")
        }
        .listRowBackground(Color.toolboxSurface)
    }

    @ViewBuilder
    private func downloadButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            Label(title, systemImage: "arrow.down.to.line")
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? Color(red: 0.067, green: 0.067, blue: 0.075) : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 22)
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .tint(enabled ? Color.toolboxGlow : Color.toolboxWell)
        .disabled(!enabled)
        if #available(iOS 26.0, *) {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
    }

    private var progress: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                if let progress = session.transferProgress {
                    if session.total > 0 {
                        Text("正在下载 · 第 \(min(session.finished + 1, session.total)) / \(session.total) 项")
                    } else {
                        Text(session.status)
                    }
                    ProgressView(progress)
                } else if session.total > 0 {
                    ProgressView(value: Double(session.finished), total: Double(session.total)) {
                        Text("\(session.status) · \(session.finished) / \(session.total)")
                    }
                } else {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(session.status)
                    }
                }
            }
            .font(.headline).monospacedDigit()
            .padding(.vertical, 10)
            Button("取消", role: .cancel) { session.cancel() }
                .accessibilityIdentifier("link-cancel")
        }
        .listRowBackground(Color.toolboxSurface)
    }

    private var exports: some View {
        Section {
            MediaSuccessLabel("已下载 \(session.files.count) 个文件")
            if session.shareURLs.count > session.files.count {
                Text("另已生成 \(session.shareURLs.count - session.files.count) 个 GIF 副本，分享全部时一并导出。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button { sharing = true } label: {
                Label("存储到文件或分享全部", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("link-share")
            if session.unsavedCount > 0 {
                Button { session.addToPhotos() } label: {
                    Label("原件存入相册（\(session.unsavedCount)）", systemImage: "photo.badge.plus")
                }
                .accessibilityIdentifier("link-photos")
            }
            if session.savedCount > 0 {
                Text("已存入相册 \(session.savedCount) 个").font(.subheadline).foregroundStyle(.secondary)
            }
        } footer: {
            Text("离开前请保存需要的文件。已下载的项目也可单独分享。")
        }
        .listRowBackground(Color.toolboxSurface)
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
                downloadButton("下载所选", enabled: session.selectedCount > 0) {
                    session.download()
                }
                .accessibilityIdentifier("link-download")
            }
            ForEach(session.items) { item in
                if let file = item.file {
                    ShareLink(item: file.url) {
                        row(item, icon: "square.and.arrow.up")
                    }
                    .accessibilityHint("单独分享这个文件")
                    .disabled(session.busy)
                    if item.link.isAnimated && !item.isTS && !session.busy {
                        gifControls(item)
                    }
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
                .font(.subheadline.weight(.semibold)).monospacedDigit()
        } footer: {
            if session.remaining > 0 {
                Text("下载会消耗流量，请保持页面打开。取消后仍可导出已完成的文件。")
            }
        }
        .listRowBackground(Color.toolboxSurface)
    }

    @ViewBuilder
    private func gifControls(_ item: DownloadChoice) -> some View {
        if let gif = item.gif {
            ShareLink(item: gif.url) {
                Label("分享 GIF · \(gif.size)", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("link-gif-share-\(item.id)")
            if item.gifSaved {
                Label("GIF 已存入相册", systemImage: "checkmark.circle.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Button { session.addToPhotos(gifID: item.id) } label: {
                    Label("将 GIF 存入相册", systemImage: "photo.badge.plus")
                }
                .accessibilityIdentifier("link-gif-photos-\(item.id)")
            }
        } else {
            Button { session.makeGIF(item.id) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("另存为 GIF", systemImage: "rectangle.stack.badge.plus")
                    Text("保留 MP4，按完整时长抽取最多 80 帧生成无声 GIF，分辨率随帧数调整。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("link-gif-\(item.id)")
        }
        if let issue = item.gifIssue {
            Text(verbatim: issue).font(.footnote).foregroundStyle(.red)
        }
    }

    private func row(_ item: DownloadChoice, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.video ? "film" : "photo")
                .font(.body.weight(.medium)).foregroundStyle(.secondary)
                .frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).foregroundStyle(.primary).monospacedDigit()
                if let file = item.file {
                    Text(item.saved ? "\(file.size) · 已存入相册" : "\(file.size) · 已下载")
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    if item.isTS {
                        Text("TS 仅支持存储到文件或分享，无法存入相册。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if let host = item.link.url.host {
                    Text(verbatim: host).font(.subheadline).foregroundStyle(.secondary)
                }
                if let issue = item.issue {
                    Text(verbatim: issue).font(.footnote).foregroundStyle(.red)
                }
            }
            Spacer()
            Image(systemName: icon)
                .foregroundStyle(item.selected ? Color.toolboxTint : Color.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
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
    var gif: MediaFile?
    var gifFolder: MediaFolder?
    var gifSaved = false
    var gifIssue: String?

    var isTS: Bool { file?.url.pathExtension.lowercased() == "ts" }
    var needsPhotoSave: Bool { file != nil && !isTS && !saved }

    var title: String {
        if link.isAnimated { return "X 动图 \(id) · MP4" }
        if link.kind == .hls {
            guard let file else { return "M3U8 点播 \(id)" }
            return "M3U8 点播 \(id) · \(file.url.pathExtension.uppercased())"
        }
        return video ? "视频 \(id)" : "图片 \(id)"
    }

    var video: Bool {
        switch link.kind {
        case .video, .hls: return true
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
    var shareURLs: [URL] { items.flatMap { [$0.file?.url, $0.gif?.url].compactMap { $0 } } }
    var savedCount: Int { items.filter(\.saved).count + items.filter(\.gifSaved).count }
    var unsavedCount: Int { items.filter(\.needsPhotoSave).count }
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
                if items[index].link.kind != .hls { progress.kind = .file }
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

    func makeGIF(_ id: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].link.isAnimated, !items[index].isTS,
              let source = items[index].file, items[index].gif == nil else { return }
        begin("正在生成 GIF…") { [self] in
            items[index].gifIssue = nil
            let progress = Progress(totalUnitCount: -1)
            transferProgress = progress
            defer { transferProgress = nil }
            // A failed or cancelled conversion never leaves a partial file beside the MP4.
            do {
                let folder = try MediaFolder()
                let url = folder.url.appendingPathComponent("动图-\(id).gif")
                try await MediaVideo.gif(source.url, to: url, progress: progress)
                try Task.checkCancellation()
                items[index].gif = try MediaFile(url)
                items[index].gifFolder = folder
            } catch {
                try Task.checkCancellation()
                items[index].gifIssue = "GIF 转换失败，MP4 已保留。\(error.localizedDescription)"
            }
        }
    }

    func addToPhotos(gifID: Int? = nil) {
        let pending = items.indices.filter { index in
            let item = items[index]
            if let gifID { return item.id == gifID && item.gif != nil && !item.gifSaved }
            return item.needsPhotoSave
        }
        guard !pending.isEmpty else { return }
        begin("正在存入相册", total: pending.count) { [self] in
            let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard permission == .authorized || permission == .limited else {
                throw MediaFailure("未获相册添加权限，可在系统设置中允许，或改用“存储到文件”。")
            }
            for index in pending {
                try Task.checkCancellation()
                guard let file = gifID == nil ? items[index].file : items[index].gif else { continue }
                let type: PHAssetResourceType = gifID == nil && items[index].video ? .video : .photo
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetCreationRequest.forAsset().addResource(with: type, fileURL: file.url, options: nil)
                    }
                    if gifID == nil {
                        items[index].saved = true
                        items[index].issue = nil
                    } else {
                        items[index].gifSaved = true
                        items[index].gifIssue = nil
                    }
                } catch {
                    try Task.checkCancellation()
                    let issue = "未能存入相册。\(error.localizedDescription)"
                    if gifID == nil { items[index].issue = issue }
                    else { items[index].gifIssue = issue }
                }
                finished += 1
            }
            if gifID == nil && unsavedCount > 0 {
                message = "有 \(unsavedCount) 项未能存入相册，可存储到文件。"
            }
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
