import SwiftUI

struct LinkDownloadView: View {
    @StateObject private var session = LinkSession()
    @State private var text = initialText
    @State private var replacement: Replacement?
    @State private var preview: DownloadChoice?
    @FocusState private var editing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.scenePhase) private var phase
    @State private var photoAccess = PhotoExport.access
    @State private var showingActions = true

    private enum Replacement { case clear, resolve }
    private static var initialText: String {
        #if DEBUG && targetEnvironment(simulator)
        if PreviewFixture.enabled { return PreviewFixture.pageURL }
        #endif
        return ""
    }

    private var stale: Bool { !session.items.isEmpty && session.source != text }
    private var showsPhotoAction: Bool { photoAccess == .available && !session.mustShareSelection }
    private var columnCount: Int {
        if session.items.count == 1 { return 1 }
        if typeSize.isAccessibilitySize || session.items.count == 2 || session.items.count == 4 { return 2 }
        return 3
    }
    private var pairedSources: Bool {
        !typeSize.isAccessibilitySize && session.items.count == 2 && galleryOrigins.count == 2
    }
    private var largeGallery: Bool {
        session.items.count > columnCount * 2 ||
            (session.items.count > 2 && session.showsOrigins && galleryOrigins.count > 1)
    }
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
        .loadedWorkspace(active: !session.items.isEmpty, trashTitle: "清除下载结果",
                         trashIdentifier: "link-trash", actionsDisabled: session.busy,
                         back: { request(.clear) },
                         trash: { request(.clear) })
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { editing = false }
            }
        }
        .sheet(item: $preview) { selected in
            DownloadPreview(session: session, initial: selected.id)
        }
        .sheet(item: $session.export) { batch in
            MediaShare(files: batch.urls, retaining: batch.files.map { $0.folder as AnyObject })
        }
        .navigationDestination(item: $session.destination) { $0.view }
        .alert("替换后会移除本页的临时文件。已经存到相册和“文件”的副本会保留。",
               isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }),
               presenting: replacement) { next in
            Button(next == .clear ? "清空" : "重新解析", role: .destructive) { perform(next) }
            Button("取消", role: .cancel) {}
        }
        .onExitTool { session.cancel() }
        .onChange(of: phase, initial: true) { _, next in
            if next == .active { photoAccess = PhotoExport.access }
        }
        .onChange(of: session.busy) { _, busy in
            if !busy { photoAccess = PhotoExport.access }
        }
    }

    private func request(_ next: Replacement) {
        guard !session.busy else { return }
        editing = false
        if session.hasTemporaryFiles { replacement = next }
        else { perform(next) }
    }

    private func perform(_ next: Replacement) {
        // An alert can outlive the state in which the replacement was requested.
        guard !session.busy else { return }
        showingActions = true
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
                .controlSize(.regular)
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
            .toolboxProminent(active: enabled)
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
            galleryGrid
            if !largeGallery { resultActions }
            if !stale && session.selectedCount > 0 {
                if session.actions.count <= 1 && session.selectedCount > 1 {
                    Text(DriveView.canTransfer
                         ? "单选视频可转 GIF 或提取字幕。只选图片可合成 PDF，最多 50 张可批量识字。无线 U 盘一次最多 32 项。"
                         : "单选视频可转 GIF 或提取字幕。只选图片可合成 PDF，最多 50 张可批量识字。")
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
                } else if item.requiresFileTransfer && item.issue == nil {
                    Text("\(item.title)可存储到“文件”或分享，当前系统不支持在应用内处理。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if item.link.isAnimated && item.selected && !item.requiresFileTransfer {
                    Divider()
                    gifControls(item).disabled(session.busy || stale)
                }
            }
        }
    }

    private var galleryGrid: some View {
        let column = GridItem(.flexible(), spacing: 7, alignment: .topLeading)
        return LazyVGrid(columns: Array(repeating: column, count: columnCount), spacing: 7) {
            if pairedSources {
                // One attachment per source. Let the longest caption size the
                // entire header row so both thumbnails stay aligned.
                ForEach(galleryOrigins, id: \.self) { origin in
                    sourceHeading(origin)
                }
                ForEach(session.items) { galleryTile($0, includingOrigin: true) }
            } else if session.showsOrigins {
                ForEach(galleryOrigins, id: \.self) { origin in
                    Section {
                        ForEach(session.items.filter { $0.link.origin == origin }) {
                            galleryTile($0, includingOrigin: true)
                        }
                    } header: {
                        sourceHeading(origin)
                    }
                }
            } else {
                ForEach(session.items) { galleryTile($0, includingOrigin: false) }
            }
        }
        .id(session.batch)
        .disabled(session.busy || stale)
    }

    private func sourceHeading(_ origin: MediaOrigin) -> some View {
        Text(verbatim: origin.downloadSourceTitle)
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var galleryOrigins: [MediaOrigin] {
        var seen = Set<MediaOrigin>()
        return session.items.map(\.link.origin).filter { seen.insert($0).inserted }
    }

    private func galleryTile(_ item: DownloadChoice, includingOrigin: Bool) -> some View {
        Button { session.toggle(item.id) } label: {
            MediaTile(link: item.link, localFile: item.file?.url, index: item.id,
                      selected: item.selected, saved: item.saved, single: session.items.count == 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.accessibilityTitle(includingOrigin: includingOrigin))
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

    private var resultActions: some View {
        VStack(spacing: 7) {
            feedback
            actions
            if !session.busy && !session.mustShareSelection && photoAccess != .available {
                PhotoAccessHelp(access: photoAccess)
            }
            if !stale && session.selectedCount > 0 && !session.busy { moreActions }
        }
    }

    @ViewBuilder private var moreActions: some View {
        let choices = session.actions
        if !choices.isEmpty {
            // A system menu reports a frame whose activation point is often
            // invalid near the bottom bar. Keep the same entry identifier and
            // reveal full-width buttons with a real 44 pt hit target.
            VStack(spacing: 8) {
                Button {
                    showingActions.toggle()
                } label: {
                    HStack {
                        Label("继续处理所选", systemImage: "square.stack.3d.up")
                        Spacer()
                        Image(systemName: showingActions ? "chevron.up" : "chevron.down")
                            .font(.caption.bold()).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("link-continue")
                .accessibilityValue(showingActions ? "已展开" : "已收起")
                .disabled(session.busy)
                if showingActions {
                    ForEach(choices, id: \.self) { action in
                        Button {
                            showingActions = false
                            session.open(action)
                        } label: {
                            Label(action.rawValue, systemImage: action.icon)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("link-open-" + action.rawValue)
                    }
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if session.busy {
            progress
        } else {
            let compactShare = showsPhotoAction && !typeSize.isAccessibilitySize
            let layout = showsPhotoAction && typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                if showsPhotoAction { photoAction }
                Button { session.processSelection(saveToPhotos: false) } label: {
                    if compactShare {
                        Label("存储到文件或分享所选", systemImage: "square.and.arrow.up")
                            .labelStyle(.iconOnly)
                            .font(.body.weight(.medium))
                            .frame(width: 48, height: 48)
                            .background(Color.toolboxWell, in: Circle())
                            .contentShape(Circle())
                    } else {
                        Label("存储到文件或分享所选", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
                .disabled(stale || session.selectedCount == 0)
                .accessibilityIdentifier("link-share")
            }
        }
    }

    @ViewBuilder private var photoAction: some View {
        let count = session.eligibleCount
        let title = count > 0 ? "保存到相册（\(count)）" : "保存到相册"
        let enabled = count > 0 && !stale
        Button {
            session.processSelection(saveToPhotos: true)
        } label: {
            Text(title).font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .toolboxProminent(glass: true, active: enabled)
        .disabled(!enabled)
        .accessibilityIdentifier("link-photos")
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
                gifActionLabel("分享 GIF · \(gif.size)", symbol: "square.and.arrow.up")
            }
            .accessibilityIdentifier("link-gif-share-\(item.id)")
            if item.gifSaved {
                Text("GIF 已保存").font(.subheadline).foregroundStyle(.secondary)
            } else if photoAccess == .available {
                Button { session.saveGIF(item.id) } label: {
                    gifActionLabel("保存 GIF 到相册", symbol: "square.and.arrow.down")
                }
                .accessibilityIdentifier("link-gif-photos-\(item.id)")
            }
        } else {
            Button { session.makeGIF(item.id) } label: {
                gifActionLabel("将动图 \(item.id) 另存为 GIF", symbol: "rectangle.stack.badge.plus")
            }
            .accessibilityIdentifier("link-gif-\(item.id)")
        }
    }

    private func gifActionLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }

    private var privacy: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "hand.raised").accessibilityHidden(true)
            Text("仅解析第一条公开链接并加载预览。X 只取本帖和一层公开引用的媒体，查询时仅将帖号发给 FxTwitter。只保存你有权下载的内容。")
        }
        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var limits: some View {
        Panel {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    limit("公开分享", "可尝试小红书、抖音、快手、X、Pinterest、Bluesky、好看视频、Streamable 和央视网点播。需要登录或验证时无法获取原件。")
                    limit("公开附件", "维基共享资源请复制单个文件页。Mastodon 目前只支持 mastodon.social 本站的公开原帖，跳过敏感内容和转发。")
                    limit("原图与动图", "优先取原件，跳过可识别的平台水印版本。画面内的标识会保留。X 动图和 Mastodon GIFV 可保留视频原件，另存为 GIF 最多抽取 80 帧。")
                    limit("文件直链", "JPG、PNG、GIF、WebP、HEIC、AVIF、TIFF、BMP，以及 MP4、MOV、M4V、3GP、3G2。AVI、MKV、WebM 和系统无法解码的视频可存到“文件”或分享。")
                    limit("M3U8 点播", "仅限未加密、音画合一的连续点播，最多 3000 个分片。不支持直播或字节范围分片。无法转成 MP4 时可保留 TS。")
                    Text("单个文件最多 512 MB。请保持应用在前台，离开前保存所需文件。")
                }
                .font(.subheadline).foregroundStyle(.secondary).padding(.top, 10)
            } label: {
                Label("支持的格式与下载限制", systemImage: "info.circle")
                    .foregroundStyle(.secondary).font(.subheadline)
            }
            .accessibilityIdentifier("link-limits")
        }
    }

    private func limit(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.medium).foregroundStyle(.primary)
            Text(detail)
        }
        .accessibilityElement(children: .combine)
    }
}
