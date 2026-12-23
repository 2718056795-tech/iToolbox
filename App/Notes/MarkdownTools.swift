import SwiftUI

struct MarkdownTools: View {
    private enum Mode: String, CaseIterable {
        case documents = "文档", subtitles = "字幕", video = "音视频", link = "链接"
    }

    @StateObject private var session = NotesSession()
    @State private var mode = Mode.documents
    @State private var link = ""
    @State private var reference = ""
    @StateObject private var resources = NoteResources()
    @State private var showResources = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 300
    @State private var picking: ImportRoute?
    @State private var photos = false
    @State private var clearing = false
    @State private var undoSummary = false
    @FocusState private var editing: Bool

    private var locale: Locale { resources.locale }
    private var format: ImportFormat {
        switch mode {
        case .documents: return .documents
        case .subtitles: return .subtitles
        case .video, .link: return .audiovisual
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if session.title.isEmpty {
                    inputs.disabled(session.busy)
                } else {
                    editor.disabled(session.busy)
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 24)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if session.importIssue != nil {
                ImportNotice(message: $session.importIssue)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.regularMaterial)
            }
        }
        .toolboxBottomBar(visible: session.busy) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.status).font(.subheadline.weight(.medium))
                    if let progress = session.progress { ProgressView(progress).labelsHidden() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("取消") { session.cancel() }.frame(minWidth: 44, minHeight: 44)
            }
        }
        .background(ToolboxBackdrop())
        .tint(Color.toolboxTint)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Markdown 笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !session.title.isEmpty {
                    Button {
                        editing = false
                        showResources = true
                    } label: {
                        Label("本机 AI 与语音包", systemImage: "cpu")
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
        .modifier(DocumentImport(route: $picking, format: format, multiple: false,
                                 issue: $session.importIssue, receive: receive))
        .sheet(isPresented: $showResources) {
            NoteResourcesView(resources: resources, extract: offlineExtraction)
        }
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
        .sheet(item: $session.share) { item in MediaShare(files: [item.url]) }
        .alert("无法完成操作", isPresented: Binding(get: { session.message != nil },
                                               set: { if !$0 { session.message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(session.message ?? "") }
        .confirmationDialog("新建后会清除当前笔记，请先导出需要的内容。", isPresented: $clearing,
                            titleVisibility: .visible) {
            Button("清除并新建", role: .destructive) { session.clear() }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("恢复到整理前的内容？整理后的修改也会移除。", isPresented: $undoSummary,
                            titleVisibility: .visible) {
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

    private var offlineExtraction: (() -> Void)? {
        guard !session.draft.isEmpty, session.beforeSummary == nil, !session.busy else { return nil }
        return { session.summarize(offlineOnly: true) }
    }

    private func receive(_ items: [ImportItem]) {
        guard let file = items.first, items.count == 1 else {
            session.importIssue = items.isEmpty ? "未收到文件，请重新选择。" : "笔记一次只支持一份文件。"
            return
        }
        do {
            let source = mode == .documents ? nil : try originalURL()
            session.importFile(file, reference: source, locale: locale)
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

    private var modePicker: some View {
        Picker("笔记来源", selection: $mode) {
            ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .onChange(of: mode) { _, _ in
            editing = false
            session.importIssue = nil
        }
    }

    @ViewBuilder private var inputs: some View {
        if typeSize.isAccessibilitySize {
            modePicker.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 44)
        } else {
            modePicker.pickerStyle(.segmented)
        }

        Panel {
            switch mode {
            case .documents:
                Label("文档转 Markdown", systemImage: "doc.text").font(.headline)
                Text("从 PDF 和 Word 文档提取正文，把 CSV 或 TSV 变成表格。也能打开 TXT、JSON 和 Markdown。")
                    .font(.subheadline).foregroundStyle(.secondary)
                primary("选择文档", "folder") { picking = .files }
                    .accessibilityIdentifier("notes-import")
                Button {
                    session.title = "文字笔记"
                    editing = true
                } label: {
                    Label("输入或粘贴文字", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("notes-new-text")
                hint("旧版 Word 请先另存为 DOCX。PDF 没有文字层的页面会在本机识别，请核对结果。")
            case .subtitles:
                Label("字幕转时间轴", systemImage: "captions.bubble").font(.headline)
                Text("选择 SRT 或 WebVTT 字幕，按播放顺序整理笔记。")
                    .font(.subheadline).foregroundStyle(.secondary)
                referenceField
                primary("选择字幕", "folder") { picking = .files }
            case .video:
                Label("本机转写", systemImage: "waveform").font(.headline)
                languagePicker
                referenceField
                primary("从相册选视频", "photo.on.rectangle") { photos = true }
                Button { picking = .files } label: {
                    Label("从文件选音频或视频", systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44)
                }
                hint("限 30 分钟以内。使用系统听写时会按需申请语音识别权限。")
            case .link:
                HStack {
                    Label("视频链接", systemImage: "link").font(.headline)
                    Spacer()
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
            if mode != .link {
                Divider()
                ImportAlternatives(format: format, route: $picking, receive: receive)
            }
        }
        if mode == .documents || mode == .subtitles {
            Button {
                editing = false
                showResources = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "cpu").font(.title2).foregroundStyle(Color.toolboxTint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("本机 AI 与语音包").font(.headline)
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
            .accessibilityLabel("本机 AI 与语音包")
            .accessibilityValue("离线摘要可用。Apple 智能，" + resources.summary.title)
            .accessibilityIdentifier("notes-resources")
        }
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "lock").accessibilityHidden(true)
            Text("本机文档和字幕可离线转换，无需 AI。链接解析、下载云端原件和安装模型时需要网络。")
        }
        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
    }

    private var languagePicker: some View {
        VStack(spacing: 4) {
            NoteLanguagePicker(resources: resources)
            Button { editing = false; showResources = true } label: {
                HStack {
                    Label("离线语音包", systemImage: "waveform")
                    Spacer()
                    Text(resources.speechTitle).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
                .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .task(id: resources.language) { await resources.refresh() }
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

    @ViewBuilder private var editor: some View {
        Panel {
            ResponsiveRow {
                Text(verbatim: session.title).font(.headline).lineLimit(2).truncationMode(.middle)
                Spacer()
                Text("\(session.draft.count) 字符").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            TextEditor(text: $session.draft)
                .focused($editing)
                .font(.system(.subheadline, design: .monospaced))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .scrollContentBackground(.hidden)
                .frame(height: min(max(editorHeight, 280), 460)).padding(10)
                .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 15))
                .privacySensitive()
                .accessibilityIdentifier("notes-editor")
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
            primary("导出 Markdown", "square.and.arrow.up") { editing = false; session.export() }
                .disabled(session.draft.isEmpty)
                .accessibilityIdentifier("notes-export")
        }
        hint("返回文件列表前，请先导出笔记，存到「文件」或分享。")
    }

    private func primary(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .foregroundStyle(Color.black.opacity(0.85)).font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        .tint(Color.toolboxGlow).controlSize(.large)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
