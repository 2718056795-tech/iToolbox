import SwiftUI

struct NoteWorkspace: View {
    private enum Mode: String, CaseIterable {
        case documents = "文档", subtitles = "字幕", video = "音视频", link = "链接"
    }

    private enum Stage: Equatable { case source, recovery, editor }

    private enum ExportKind: String, CaseIterable {
        case markdown = "Markdown", plainText = "纯文本 TXT", pdf = "PDF", subtitles = "字幕 SRT"
    }

    var movie: DownloadedFile? = nil
    var screenText = false
    var images: [DownloadedFile]? = nil
    @State private var copied = false
    @StateObject private var session = NotesSession()
    @AppStorage(NoteDocumentOpening.preferenceKey) private var documentOpening = NoteDocumentOpening.initial
    @State private var mode = Mode.documents
    @State private var exportFormat = ExportKind.markdown
    @State private var pdfSource = false
    @State private var focusWhisper = false
    @ObservedObject private var assets = WhisperAssets.shared
    @State private var link = ""
    @State private var reference = ""
    @StateObject private var resources = NoteResources()
    @State private var showResources = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 300
    @ScaledMetric(relativeTo: .body) private var compactEditorHeight: CGFloat = 108
    @State private var photos = false
    @State private var clearing = false
    @State private var originalDownloadDraft: String?
    @State private var confirmReturn = false
    @State private var undoSummary = false
    @FocusState private var editing: Bool

    private var locale: Locale { resources.locale }
    private var inlineNotice: Bool { typeSize.isAccessibilitySize || verticalSizeClass == .compact }
    private var openedFromDownload: Bool { movie != nil || !(images ?? []).isEmpty }
    private var stage: Stage {
        if session.title.isEmpty { return .source }
        return session.unfinished == nil ? .editor : .recovery
    }
    private var needsWorkspaceBack: Bool {
        guard openedFromDownload else { return stage != .source }
        guard stage == .editor, let originalDownloadDraft else { return false }
        return session.draft != originalDownloadDraft
    }
    private var format: ImportFormat {
        switch mode {
        case .documents: return .documents
        case .subtitles: return .subtitles
        case .video, .link: return .audiovisual
        }
    }

    var body: some View {
        let customBack = needsWorkspaceBack
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    if inlineNotice { ImportNotice(message: $session.importIssue) }
                    if let report = session.imageReport, !session.busy {
                        imageReport(report)
                    }
                    switch stage {
                    case .source:
                        sourcePanel.disabled(session.busy)
                    case .recovery:
                        if let batch = session.unfinished { recovery(batch).disabled(session.busy) }
                    case .editor:
                        editor(proxy).disabled(session.busy)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
                .id("notes-workspace-start")
            }
            .onChange(of: stage) {
                if !editing {
                    proxy.scrollTo("notes-workspace-start", anchor: .top)
                }
            }
            .onChange(of: session.importIssue) {
                if inlineNotice && session.importIssue != nil {
                    proxy.scrollTo("notes-workspace-start", anchor: .top)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !inlineNotice && session.importIssue != nil {
                ImportNotice(message: $session.importIssue)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.regularMaterial)
            }
        }
        .toolboxBottomBar(visible: session.busy) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.isCancelling ? "正在取消…" : session.status)
                        .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    if let progress = session.progress, !session.isCancelling {
                        WorkProgressView(progress: progress)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("取消") { session.cancel() }.frame(minWidth: 44, minHeight: 44)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(session.isCancelling)
            }
        }
        .background(ToolboxBackdrop())
        .tint(Color.toolboxTint)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(images == nil ? "笔记与转写" : "批量识字")
        .navigationBarTitleDisplayMode(.inline)
        .loadedWorkspace(active: customBack,
                         backTitle: openedFromDownload ? "返回下载结果" : "返回选择文件",
                         trashTitle: "清除当前笔记", trashIdentifier: "notes-trash",
                         actionsDisabled: openedFromDownload && session.busy,
                         back: {
                             if openedFromDownload { confirmReturn = true }
                             else { clearing = true }
                         },
                         trash: { clearing = true })
        .toolbar {
            if openedFromDownload && stage != .source && !customBack {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { clearing = true } label: {
                        Image(systemName: "trash")
                    }
                    .tint(.red)
                    .disabled(session.busy)
                    .accessibilityLabel("清除当前笔记")
                    .accessibilityIdentifier("notes-trash")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !session.title.isEmpty {
                    Button {
                        editing = false
                        showResources = true
                    } label: {
                        Label("摘要与语音包", systemImage: "cpu")
                    }
                    .disabled(session.busy)
                    .accessibilityIdentifier("notes-resources")
                    Button("新建") { clearing = true }.disabled(session.busy)
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起") { editing = false }
            }
        }
        .modifier(session.documentImport(format: format, receive: receive))
        .sheet(isPresented: $showResources, onDismiss: { focusWhisper = false }) {
            NoteResourcesView(resources: resources, extract: offlineExtraction, resuming: session.unfinished != nil,
                              focusWhisper: focusWhisper, assets: assets)
        }
        .task { await assets.checkIfNeeded() }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active { resources.summary = .current }
        }
        .sheet(isPresented: $photos) {
            MediaPicker(mode: .audio) { results in
                photos = false
                do { session.importMovie(results, reference: try originalURL(), locale: locale) }
                catch { session.message = error.localizedDescription }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $session.share) { item in MediaShare(files: [item.url], folder: item.folder) }
        .alert("无法完成操作", isPresented: Binding(get: { session.message != nil },
                                               set: { if !$0 { session.message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(session.message ?? "") }
        .alert("新建后会清除当前笔记，请先导出需要的内容。", isPresented: $clearing) {
            Button("清除并新建", role: .destructive) { startNewNote() }
            Button("取消", role: .cancel) {}
        }
        .alert("放弃当前笔记的修改？", isPresented: $confirmReturn) {
            Button("放弃修改并返回", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        } message: {
            Text("返回下载结果后，未导出的修改将丢失。")
        }
        .alert("恢复到整理前的内容？整理后的修改也会移除。", isPresented: $undoSummary) {
            Button("恢复原文", role: .destructive) { session.restore() }
            Button("取消", role: .cancel) {}
        }
        .onExitTool { session.cancel() }
        .onAppear {
            resources.summary = .current
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-itb-notes-fixture") && session.title.isEmpty {
                if let body = try? TimelineNotes.markdown([NoteCue(start: 2, text: "沿海岸步道向北。"),
                    NoteCue(start: 86, text: "傍晚抵达灯塔，记录日落前的光线。")], title: "海边散步", source: nil) {
                    session.draft = body
                    session.title = "海边散步"
                }
            }
            #endif
        }
    }

    private func startNewNote() {
        guard !session.busy else { return }
        editing = false
        reference = ""
        link = ""
        exportFormat = .markdown
        pdfSource = false
        copied = false
        originalDownloadDraft = nil
        session.clear()
    }

    private var offlineExtraction: (() -> Void)? {
        guard session.unfinished == nil, !session.draft.isEmpty, session.beforeSummary == nil, !session.busy else { return nil }
        return { session.summarize(offlineOnly: true) }
    }

    private func receive(_ items: [ImportItem], request: UUID) {
        guard session.acceptsImport(request) else { return }
        guard let file = items.first, items.count == 1 else {
            session.importIssue = items.isEmpty ? "未收到文件，请重新选择。" : "笔记一次只支持一份文件。"
            return
        }
        do {
            let source = mode == .documents ? nil : try originalURL()
            session.importFile(file, request: request, reference: source, locale: locale)
        } catch { session.importIssue = error.localizedDescription }
    }

    private func originalURL() throws -> URL? {
        let raw = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return nil }
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https",
              ShareURL.matches(url, "youtube.com", "youtu.be", "bilibili.com", "b23.tv") else {
            throw MediaFailure("原视频地址可留空，或填写哔哩哔哩、YouTube 的 HTTPS 视频地址。")
        }
        // Validate the timestamp link format before starting a lengthy transcription.
        try TimelineNotes.validate(url)
        return url
    }

    @ViewBuilder private var sourcePanel: some View {
        if let images {
            ImageTextPanel(session: session, downloads: images)
        } else if let movie {
            if screenText {
                HardSubtitleView(session: session, initialURL: movie.file.url)
            } else {
                Panel {
                    Label("转写已下载的视频", systemImage: "waveform").font(.headline)
                    Text(verbatim: movie.file.url.lastPathComponent).font(.subheadline).privacySensitive()
                    languagePicker
                    primary("开始转写", "waveform") {
                        session.transcribeDownload(movie.file, folder: movie.folder, locale: locale)
                    }
                    .accessibilityIdentifier("notes-transcribe-download")
                    hint("支持 30 分钟以内的视频。请保持应用在前台，无需再次下载。")
                }
            }
        } else {
            inputs
        }
    }

    private func imageReport(_ report: String) -> some View {
        Panel {
            ResponsiveRow {
                Text(report).font(.headline).monospacedDigit()
                Spacer(minLength: 4)
                if !session.title.isEmpty {
                    Button {
                        editing = false
                        do {
                            let text = try PlainNoteText.render(session.draft)
                            UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
                            copied = true
                        } catch { session.message = error.localizedDescription }
                    } label: {
                        Label(copied ? "已复制" : "复制文字", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(minHeight: 44)
                    }
                    .disabled(session.draft.isEmpty)
                    .accessibilityIdentifier("ocr-copy")
                    .onChange(of: session.draft) { copied = false }
                }
            }
            if !session.imageIssues.isEmpty {
                DisclosureGroup("查看 \(session.imageIssues.count) 项未识别的原因") {
                    ForEach(session.imageIssues.indices, id: \.self) { index in
                        Text(verbatim: session.imageIssues[index])
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                    }
                }
                .font(.subheadline)
            }
        }
    }

    private var sourceChoice: some View {
        GlassTabs("笔记来源", selection: Binding(get: { mode }, set: { next in
            guard next != mode else { return }
            session.invalidateImport()
            mode = next
            editing = false
            reference = ""
            session.importIssue = nil
        }), options: Mode.allCases, title: { $0.rawValue })
    }

    @ViewBuilder private var inputs: some View {
        sourceChoice

        Panel {
            switch mode {
            case .documents:
                Label("提取文档文字", systemImage: "doc.text").font(.headline)
                Text("支持 PDF、DOCX、TXT、Markdown、JSON、CSV 和 TSV。")
                    .font(.subheadline).foregroundStyle(.secondary)
                let retry = session.retryingDocument
                primary(retry ? "重新选择文档" : "选择文档", "doc") {
                    session.pickDocument(documentOpening)
                }
                .accessibilityIdentifier("notes-import")
                if retry || documentOpening == .confirm {
                    hint(documentOpening == .tap
                         ? "这次用「选中后确认」。勾选一份文档，再点「打开」。原设置不变。"
                         : "选中一份文档，再点「打开」。")
                        .accessibilityIdentifier("notes-confirm-open")
                } else {
                    hint("轻点文档即可打开。若仍停在「文件」，请取消后重新选择，再点「打开」。")
                        .accessibilityIdentifier("notes-tap-help")
                    Button { session.pickDocument(.confirm) } label: {
                        Label("仅本次选中后确认", systemImage: "checkmark.circle")
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("notes-confirm-once")
                }
                if retry || session.retriedDocument {
                    hint(ImportAlternatives.noteRetryHelp)
                        .accessibilityIdentifier("notes-import-alternatives")
                }
                importAlternatives
                Divider()
                Button {
                    session.startTextNote()
                    editing = true
                } label: {
                    Label("输入或粘贴文字", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("notes-new-text")
                hint("旧版 Word 请先另存为 DOCX。PDF 没有文字层的页面会在本机识别，请核对结果。")
            case .subtitles:
                Label("字幕转时间轴", systemImage: "captions.bubble").font(.headline)
                Text("导入 SRT 或 WebVTT，生成可编辑的时间轴笔记。原字幕可继续导出为 SRT。")
                    .font(.subheadline).foregroundStyle(.secondary)
                referenceField
                primary("选择字幕", "folder") { session.picking = .files }
            case .video:
                Label("音视频转写", systemImage: "waveform").font(.headline)
                languagePicker
                referenceField
                primary("从相册选视频", "photo.on.rectangle") {
                    session.invalidateImport()
                    photos = true
                }
                Button { session.picking = .files } label: {
                    Label("从文件选音频或视频", systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44)
                }
                hint("支持 30 分钟以内的音视频，全程本机处理。可导出字幕、TXT 或 Markdown。")
            case .link:
                ResponsiveRow {
                    Label("链接转笔记", systemImage: "link").font(.headline)
                    Spacer(minLength: 0)
                    PasteButton(payloadType: String.self) { strings in
                        link = strings.joined(separator: "\n")
                        editing = false
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                }
                TextField("粘贴视频地址或分享文案", text: $link, axis: .vertical)
                    .focused($editing)
                    .lineLimit(3, reservesSpace: true)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(13).background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 14))
                languagePicker
                primary("生成视频笔记", "text.badge.plus") {
                    editing = false
                    session.fromLink(link, locale: locale)
                }
                .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                hint("哔哩哔哩只读公开字幕。其他支持的分享链接会下载首段视频到本机转写，可能消耗较多流量。X 帖子通过 FxTwitter 解析。仅处理你有权使用的内容。")
            }
            if mode == .subtitles || mode == .video {
                Divider()
                importAlternatives
            }
        }
        if mode == .subtitles { HardSubtitleView(session: session) }
        if mode == .documents || mode == .subtitles {
            Button {
                editing = false
                showResources = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "cpu").font(.title2).foregroundStyle(Color.toolboxTint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("摘要与语音包").font(.headline)
                        Text(resources.summary == .ready ? "离线摘要可用 · Apple 智能已就绪" : "离线摘要可用，无需下载").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
                .multilineTextAlignment(.leading)
                .padding(18)
                .panelSurface()
            }
            .buttonStyle(PanelButtonStyle())
            .accessibilityLabel("摘要与语音包")
            .accessibilityValue("离线摘要可用。Apple 智能，" + resources.summary.title)
            .accessibilityIdentifier("notes-resources")
        }
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "lock").accessibilityHidden(true)
            Text("本机文档和字幕可离线转换，无需 AI。链接解析、下载云端原件和安装模型时需要网络。")
        }
        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
    }

    private var importAlternatives: some View {
        ImportAlternatives(format: format, route: $session.picking) { [request = session.importID] items in
            guard session.acceptsImport(request) else { return }
            session.invalidateImport()
            receive(items, request: session.importID)
        }
    }

    private var languagePicker: some View {
        VStack(spacing: 4) {
            NoteLanguagePicker(resources: resources)
            Button { editing = false; showResources = true } label: {
                ResponsiveRow {
                    Label("离线语音包", systemImage: "waveform")
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Text(resources.speechTitle).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }
                }
                .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }
            if resources.language != "zh-HK" { whisperSettings }
        }
        .task(id: resources.language) { await resources.refresh() }
        .task(id: assets.mode) {
            guard assets.mode == .whisper, assets.ready else { return }
            _ = try? await assets.route(for: resources.language).context()
        }
    }

    private var whisperSettings: some View {
        Button {
            editing = false
            focusWhisper = true
            showResources = true
        } label: {
            ResponsiveRow {
                Label(assets.ready ? "转写方式" : "Whisper 离线转写", systemImage: "cpu")
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    Text(assets.ready ? (assets.mode == .automatic ? "自动 · Whisper 备用" : assets.mode.rawValue) : assets.badge)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
            }
            .font(.subheadline)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("whisper-options")
    }

    private var referenceField: some View {
        DisclosureGroup("添加原视频链接（可选）") {
            TextField("哔哩哔哩或 YouTube 网址", text: $reference)
                .keyboardType(.URL).focused($editing)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 14))
            hint("生成可跳转的时间戳。留空时只显示播放时间。")
        }
        .font(.subheadline)
    }

    private func recovery(_ batch: SpeechBatch) -> some View {
        VStack(spacing: 14) {
            Panel {
                Label("转写未完成", systemImage: "exclamationmark.circle")
                    .font(.headline)
                    .accessibilityIdentifier("notes-interrupted")
                let count = batch.parts.count - batch.pending.count
                ProgressView(value: Double(count), total: Double(batch.parts.count)) {
                    Text("已完成 \(count) / \(batch.parts.count) 段")
                        .font(.subheadline).monospacedDigit()
                }
                Text("识别语言  \(resources.languageTitle)")
                    .font(.subheadline)
                Text("待转写时段  \(batch.missingTimes)")
                    .font(.subheadline).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("notes-missing-times")
                if let issue = batch.lastIssue {
                    hint(issue).accessibilityIdentifier("notes-last-issue")
                }
                if resources.language != "zh-HK" { whisperSettings }
                primary("重试未完成片段", "arrow.clockwise") {
                    session.retryUnfinished()
                }
                .accessibilityIdentifier("notes-retry")
                hint("在本页保留临时音视频，重试无需再次下载。仅列出前三处未完成时段。")
                if session.draft.isEmpty {
                    Button("返回选择来源") { startNewNote() }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            if !session.draft.isEmpty {
                Panel {
                    Text("已识别内容").font(.headline)
                    Text(verbatim: session.draft).font(.subheadline).lineLimit(8)
                        .foregroundStyle(.secondary).privacySensitive()
                        .accessibilityIdentifier("notes-recovered-text")
                    Button { session.keepPartial() } label: {
                        Label("保留已有内容并编辑", systemImage: "square.and.pencil")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("notes-keep-partial")
                    hint("将标注未完成的时段并释放临时音视频，之后可编辑和导出笔记。")
                }
            }
        }
    }

    @ViewBuilder private func editor(_ scroll: ScrollViewProxy) -> some View {
        Panel {
            ResponsiveRow {
                Text(verbatim: session.title).font(.headline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true).privacySensitive()
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text("\(session.draft.count) 字符").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            draftEditor
            if let saved = session.beforeSummary {
                Button("恢复生成前的原文") { editing = false; undoSummary = true }.frame(minHeight: 44)
                switch saved.kind {
                case .model:
                    hint("摘要由 Apple 智能在本机生成，请与原文核对。")
                case .offline:
                    hint("离线摘要已按原文顺序列出重点，保留原句和时间戳。")
                case .fallback:
                    hint("系统模型未完成生成，已自动改用离线摘要。原文保留在要点下方。")
                        .accessibilityIdentifier("notes-summary-fallback")
                }
            } else {
                ResponsiveRow {
                    Button { editing = false; session.summarize() } label: {
                        Label("生成本机摘要", systemImage: resources.summary == .ready ? "sparkles" : "text.quote")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("notes-generate-summary")
                    if resources.summary == .ready {
                        Spacer(minLength: 0)
                        Button { editing = false; session.summarize(offlineOnly: true) } label: {
                            Label("提取原文要点", systemImage: "text.quote").frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("notes-extract-highlights")
                    }
                }
                .disabled(session.draft.isEmpty)
                .font(.subheadline.weight(.medium))
                if resources.summary != .ready {
                    hint("离线提取最多 5 条原文要点，无需 Apple 智能或语音包。")
                }
            }
            exportControls
        }
        switch exportFormat {
        case .markdown:
            hint("保留编辑框中的标记和排版。返回文件列表前请先保存。")
        case .plainText:
            hint("保留正文和时间戳，移除常用排版标记。返回文件列表前请先保存。")
        case .pdf:
            hint(pdfSource ? "A4 原文会显示所有标记、链接和文件路径。分享前请检查是否含有隐私信息。"
                 : "A4 文字版。保留基础标题和列表，表格按文本换行，不加载链接或图片。")
        case .subtitles:
            hint(session.partialCaptions
                 ? "仅导出已识别的片段，缺失时段会留空。字幕不含摘要和笔记修改。"
                 : "使用导入或识别时的字幕，不含摘要和笔记修改。自动转写的时间可能有偏差，请按原片核对。")
        }
        if !session.captions.isEmpty {
            if #available(iOS 18.0, *) {
                BilingualSubtitlePanel(session: session) { editing = false }
            } else {
                hint("双语字幕需要 iOS 18 或更高版本。可在上方导出原文 SRT。")
                    .accessibilityIdentifier("notes-translation-unavailable")
            }
        }
        NoteMindMapPanel(session: session, dismissKeyboard: { editing = false }) {
            scroll.scrollTo("notes-mind-map-panel", anchor: .center)
        }
        .id("notes-mind-map-panel")
    }

    private var draftEditor: some View {
        let measurementLimit = 600
        let sample = session.draft.prefix(measurementLimit + 1)
        let shortDraft = sample.count <= measurementLimit
        let maximum = min(max(editorHeight, 280), 460)
        let minimum = shortDraft ? min(compactEditorHeight, maximum) : maximum
        // Measure short drafts at the actual column width. Long drafts keep a
        // bounded, scrollable editor without a second layout pass for the text.
        return ZStack {
            if shortDraft {
                Text(verbatim: String(sample) + "\n ")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5).padding(.vertical, 8)
                    .hidden().accessibilityHidden(true)
            }
        }
        .frame(minHeight: minimum, maxHeight: maximum, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            TextEditor(text: $session.draft)
                .focused($editing)
                .font(.body)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("笔记正文")
                .accessibilityIdentifier("notes-editor")
        }
        .padding(10)
        .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 15))
        .privacySensitive()
        .onAppear {
            // Reopening a tab or dismissing a sheet must not accept the edits as the original.
            if openedFromDownload && originalDownloadDraft == nil {
                originalDownloadDraft = session.draft
            }
        }
    }

    private var exportControls: some View {
        let formats = session.captions.isEmpty ? [.markdown, .plainText, .pdf] : ExportKind.allCases
        return VStack(spacing: 12) {
            GlassTabs("导出格式", selection: $exportFormat, options: formats, title: {
                if formats.count <= 3 { return $0.rawValue }
                switch $0 {
                case .markdown: return "MD"
                case .plainText: return "TXT"
                case .pdf: return "PDF"
                case .subtitles: return "字幕 SRT"
                }
            })
            .accessibilityIdentifier("notes-export-format")
            if exportFormat == .pdf {
                Toggle("保留 Markdown 原文", isOn: $pdfSource)
                    .accessibilityIdentifier("notes-pdf-source")
            }
            primary(exportTitle, "square.and.arrow.up") {
                editing = false
                switch exportFormat {
                case .markdown: session.export(as: .markdown)
                case .plainText: session.export(as: .plainText)
                case .pdf: session.exportPDF(source: pdfSource)
                case .subtitles: session.exportSubtitles()
                }
            }
            .disabled(exportFormat == .subtitles ? session.captions.isEmpty : session.draft.isEmpty)
            .accessibilityIdentifier("notes-export")
        }
    }

    private var exportTitle: String {
        switch exportFormat {
        case .markdown: return "导出 Markdown"
        case .plainText: return "导出 TXT"
        case .pdf: return "导出 PDF"
        case .subtitles: return "导出 SRT"
        }
    }

    private func primary(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .toolboxProminent().buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
