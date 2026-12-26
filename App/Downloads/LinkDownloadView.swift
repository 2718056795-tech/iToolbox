import SwiftUI

struct LinkDownloadView: View {
    @StateObject private var session = LinkSession()
    @State private var text = initialText
    @State private var replacement: Replacement?
    @State private var preview: DownloadChoice?
    @FocusState private var editing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    private enum Replacement { case clear, resolve }
    private static var initialText: String {
        #if DEBUG && targetEnvironment(simulator)
        if PreviewFixture.enabled { return PreviewFixture.pageURL }
        #endif
        return ""
    }

    private var stale: Bool { !session.items.isEmpty && session.source != text }
    private var columnCount: Int {
        if session.items.count == 1 { return 1 }
        if typeSize.isAccessibilitySize || session.items.count == 2 || session.items.count == 4 { return 2 }
        return 3
    }
    private var largeGallery: Bool { session.items.count > columnCount * 2 }
    private var dockActions: Bool {
        largeGallery && !typeSize.isAccessibilitySize && heightClass != .compact && !editing
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                composer
                if !session.items.isEmpty {
                    gallery
                } else if session.busy {
                    Panel { progress }
                } else {
                    feedback.padding(.horizontal, 6)
                }
                privacy
                limits
            }
            .padding(.horizontal, 16)
            .padding(.top, 10).padding(.bottom, 20)
        }
        .toolboxBottomBar(visible: dockActions) {
            resultActions
        }
        .background(ToolboxBackdrop())
        .tint(Color.toolboxTint)
        .navigationTitle("链接下载")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { editing = false }
            }
        }
        .sheet(item: $preview) { selected in
            DownloadPreview(session: session, initial: selected.id)
        }
        .sheet(item: $session.export) { MediaShare(files: $0.urls) }
        .navigationDestination(item: $session.destination) { $0.view }
        .confirmationDialog("替换后会移除本页的临时文件。已经存到相册和“文件”的副本会保留。",
                            isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }),
                            titleVisibility: .visible, presenting: replacement) { next in
            Button(next == .clear ? "清空" : "重新解析", role: .destructive) { perform(next) }
            Button("取消", role: .cancel) {}
        }
        .onExitTool { session.cancel() }
    }

    private func request(_ next: Replacement) {
        editing = false
        if session.hasTemporaryFiles { replacement = next }
        else { perform(next) }
    }

    private func perform(_ next: Replacement) {
        switch next {
        case .clear:
            text = ""
            session.clear()
        case .resolve:
            session.resolve(text)
        }
    }

    private var composer: some View {
        Panel {
            ResponsiveRow {
                Label {
                    Text("分享链接").font(.headline)
                } icon: {
                    Image(systemName: "link").foregroundStyle(Color.toolboxTint)
                }
                Spacer(minLength: 0)
                PasteButton(payloadType: String.self) { strings in
                    text = strings.joined(separator: "\n")
                    editing = false
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("link-paste")
            }
            HStack(alignment: .top, spacing: 0) {
                TextField("输入网址或粘贴整段分享文案", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(3, reservesSpace: true)
                    .focused($editing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.vertical, 13).padding(.leading, 14)
                    .padding(.trailing, text.isEmpty ? 14 : 0)
                    .accessibilityIdentifier("link-input")
                if !text.isEmpty {
                    Button { request(.clear) } label: {
                        Label("清空", systemImage: "xmark.circle.fill")
                            .labelStyle(.iconOnly).foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("link-clear")
                }
            }
            .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            let enabled = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button { request(.resolve) } label: {
                Label(session.items.isEmpty || stale ? "解析链接" : "重新解析",
                      systemImage: session.items.isEmpty || stale ? "magnifyingglass" : "arrow.clockwise")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 22)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(!enabled)
            .accessibilityIdentifier("link-resolve")
        }
        .disabled(session.busy)
    }

    @ViewBuilder private var feedback: some View {
        if let message = session.message {
            Text(verbatim: message).font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("link-message")
        } else if session.savedCount > 0 && !session.busy {
            MediaSuccessLabel("已保存 \(session.savedCount) 项到相册")
                .accessibilityIdentifier("link-saved-count")
        }
    }

    private var gallery: some View {
        Panel {
            ResponsiveRow {
                Text("已选 \(session.selectedCount) / \(session.items.count)")
                    .font(.headline).monospacedDigit()
                Spacer()
                HStack(spacing: 12) {
                    Button {
                        editing = false
                        preview = session.items.first(where: \.selected) ?? session.items.first
                    } label: {
                        Text("预览").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("link-preview")
                    if session.items.count > 1 {
                        Button { session.selectAll() } label: {
                            Text(session.selectedCount == session.items.count ? "取消全选" : "全选")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("link-select-all")
                    }
                }
                .font(.subheadline.weight(.medium))
                .disabled(session.busy || stale)
            }
            if stale {
                ResponsiveRow {
                    Text("链接已修改，请重新解析。").foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button {
                        editing = false
                        text = session.restoreSource()
                    } label: {
                        Text("恢复上一条").frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .disabled(session.busy)
                    .accessibilityIdentifier("link-restore")
                }
                .font(.subheadline)
            }
            // If there is no room for a dock, keep actions near the selection count.
            if largeGallery && !dockActions { resultActions }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: columnCount), spacing: 7) {
                ForEach(session.items) { item in
                    Button { session.toggle(item.id) } label: {
                        MediaTile(link: item.link, localFile: item.file?.url, index: item.id,
                                  selected: item.selected, saved: item.saved, single: session.items.count == 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityValue((item.saved ? "已保存，" : "") + (item.selected ? "已选" : "未选"))
                    .accessibilityAction(named: Text("预览")) { preview = item }
                    .contextMenu {
                        Button { preview = item } label: { Label("预览", systemImage: "eye") }
                        Button { session.toggle(item.id) } label: {
                            Label(item.selected ? "取消选择" : "选择", systemImage: item.selected ? "circle" : "checkmark.circle")
                        }
                    }
                    .accessibilityIdentifier("link-item-\(item.id)")
                }
            }
            .id(session.batch)
            .disabled(session.busy || stale)
            if !largeGallery { resultActions }
            if !stale && session.selectedCount > 0 {
                if session.actions.count <= 1 && session.selectedCount > 1 {
                    Text("单选视频可转 GIF 或提取字幕。只选图片可合成 PDF，最多 50 张可批量识字。无线 U 盘一次最多 32 项。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(session.items) { item in
                if let reason = item.issue {
                    Text("\(item.title) · \(reason)").font(.footnote).foregroundStyle(.secondary)
                }
                if item.isTS && item.issue == nil {
                    Text("\(item.title) 已合并为 TS，可用分享按钮存到“文件”。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if item.link.isAnimated && item.selected {
                    Divider()
                    gifControls(item).disabled(session.busy || stale)
                }
            }
        }
    }

    private var resultActions: some View {
        VStack(spacing: 7) {
            feedback
            actions
            if !stale && session.selectedCount > 0 && !session.busy { moreActions }
        }
    }

    @ViewBuilder private var moreActions: some View {
        let choices = session.actions
        if !choices.isEmpty {
            Menu {
                ForEach(choices, id: \.self) { action in
                    Button { session.open(action) } label: {
                        Label(action.rawValue, systemImage: action.icon)
                    }
                    .accessibilityIdentifier("link-open-" + action.rawValue)
                }
            } label: {
                HStack {
                    Label("继续处理所选", systemImage: "square.stack.3d.up")
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("link-continue")
            .disabled(session.busy)
        }
    }

    @ViewBuilder private var actions: some View {
        if session.busy {
            progress
        } else {
            HStack(spacing: 10) {
                let count = session.eligibleCount
                let title = count > 0 ? "保存到相册（\(count)）" : "保存到相册"
                let enabled = count > 0 && !stale
                let save = Button {
                    session.processSelection(saveToPhotos: true)
                } label: {
                    Text(title).font(.body.weight(.semibold))
                        .foregroundStyle(enabled ? Color.black.opacity(0.85) : Color.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .tint(enabled ? Color.toolboxGlow : Color.toolboxWell)
                .disabled(!enabled)
                .accessibilityIdentifier("link-photos")
                if #available(iOS 26.0, *) {
                    save.buttonStyle(.glassProminent)
                } else {
                    save.buttonStyle(.borderedProminent)
                }
                Button { session.processSelection(saveToPhotos: false) } label: {
                    Label("存储到文件或分享所选", systemImage: "square.and.arrow.up")
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.medium))
                        .frame(width: 48, height: 48)
                        .background(Color.toolboxWell, in: Circle())
                        .contentShape(Circle())
                }
                .disabled(stale || session.selectedCount == 0)
                .accessibilityIdentifier("link-share")
            }
        }
    }

    private var progress: some View {
        HStack(spacing: 12) {
            if session.transferProgress == nil { ProgressView().controlSize(.small) }
            VStack(alignment: .leading, spacing: 5) {
                Text(session.isCancelling ? (session.committingPhoto ? "保存当前项后停止…" : "正在取消…") : session.status)
                    .monospacedDigit()
                if let transfer = session.transferProgress { ProgressView(transfer).labelsHidden() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !session.committingPhoto || !session.lastPhoto {
                Button { session.cancel() } label: {
                    Text(session.committingPhoto ? "停止后续保存" : "取消")
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .disabled(session.isCancelling)
                .accessibilityIdentifier("link-cancel")
            }
        }
        .font(.subheadline).frame(minHeight: 46)
    }

    @ViewBuilder
    private func gifControls(_ item: DownloadChoice) -> some View {
        if let gif = item.gif {
            ShareLink(item: gif.url) {
                Label("分享 GIF · \(gif.size)", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("link-gif-share-\(item.id)")
            if item.gifSaved {
                Text("GIF 已保存").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Button("保存 GIF 到相册") { session.saveGIF(item.id) }
                    .accessibilityIdentifier("link-gif-photos-\(item.id)")
            }
        } else {
            Button { session.makeGIF(item.id) } label: {
                Label("将动图 \(item.id) 另存为 GIF", systemImage: "rectangle.stack.badge.plus")
            }
            .accessibilityIdentifier("link-gif-\(item.id)")
        }
    }

    private var privacy: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "hand.raised").accessibilityHidden(true)
            Text("仅解析第一条公开链接并加载预览。X 帖子通过 FxTwitter 查询。只保存你有权下载的内容。")
        }
        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var limits: some View {
        Panel {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text("小红书和抖音优先下载无水印源文件。预览与原件可能不同。会跳过可识别的平台水印版，作者已嵌入画面的标识会保留。")
                    Text("X 图片优先取原尺寸。X 动图原件为 MP4，另存为 GIF 时按完整时长抽取最多 80 帧。")
                    Text("M3U8 仅支持公开、未加密的点播，最多 3000 个分片。暂不支持直播、音画分离、不连续的分片或按字节范围读取。TS 请存储到“文件”。")
                    Text("单个文件最多 512 MB。下载时请保持应用在前台，返回文件列表前请保存或分享所需文件。")
                }
                .font(.subheadline).foregroundStyle(.secondary).padding(.top, 10)
            } label: {
                Label("支持的格式与下载限制", systemImage: "info.circle")
                    .foregroundStyle(.secondary).font(.subheadline)
            }
            .accessibilityIdentifier("link-limits")
        }
    }
}
