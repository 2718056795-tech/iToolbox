import SwiftUI
import UniformTypeIdentifiers

struct MarkdownTools: View {
    private enum Mode: String, CaseIterable {
        case documents = "文档", subtitles = "字幕", video = "音视频", link = "链接"
    }

    @StateObject private var session = NotesSession()
    @State private var mode = Mode.documents
    @State private var link = ""
    @State private var reference = ""
    @State private var language = "zh-CN"
    @State private var picking = false
    @State private var photos = false
    @State private var clearing = false
    @State private var undoSummary = false
    @FocusState private var editing: Bool

    private var locale: Locale { Locale(identifier: language) }
    private var types: [UTType] {
        switch mode {
        case .documents:
            return [.pdf, .plainText, .commaSeparatedText, .json] +
                ["tsv", "docx", "md", "markdown"].compactMap { UTType(filenameExtension: $0) }
        case .subtitles: return ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }
        default: return [.movie, .audio]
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
                if session.busy {
                    Panel {
                        HStack {
                            Text(session.status)
                            Spacer()
                            Button("取消") { session.cancel() }
                        }
                        if let progress = session.progress { ProgressView(progress).labelsHidden() }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 24)
        }
        .background(ToolboxBackdrop())
        .tint(Color.toolboxTint)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Markdown 笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !session.title.isEmpty {
                    Button("新建") { clearing = true }.disabled(session.busy)
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起") { editing = false }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: types) { result in
            do {
                let file = try result.get()
                let ext = file.pathExtension.lowercased()
                if mode == .documents, !["docx","pdf","txt","csv","tsv","md","markdown","json"].contains(ext) {
                    throw MediaFailure("请选择 PDF、DOCX、TXT、CSV、TSV、JSON 或 Markdown 文件。")
                }
                if mode == .subtitles && !["srt","vtt"].contains(ext) {
                    throw MediaFailure("请选择 SRT 或 WebVTT 字幕。")
                }
                let source = mode == .documents ? nil : try originalURL()
                session.importFile(file, reference: source, locale: locale)
            } catch { session.message = error.localizedDescription }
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
        .confirmationDialog("恢复到生成摘要前的内容？生成后的修改也会移除。", isPresented: $undoSummary,
                            titleVisibility: .visible) {
            Button("恢复原文", role: .destructive) { session.restore() }
            Button("取消", role: .cancel) {}
        }
        .onDisappear { session.cancel() }
        .onAppear {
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

    @ViewBuilder private var inputs: some View {
        Picker("笔记来源", selection: $mode) {
            ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .onChange(of: mode) { _, _ in editing = false }

        Panel {
            switch mode {
            case .documents:
                Label("文档转 Markdown", systemImage: "doc.text").font(.headline)
                Text("从 PDF 和 Word 文档提取正文，把 CSV 或 TSV 变成表格。也能打开 TXT、JSON 和 Markdown。")
                    .font(.subheadline).foregroundStyle(.secondary)
                primary("选择文档", "folder") { picking = true }
                    .accessibilityIdentifier("notes-import")
                hint("Word 支持 DOCX。PDF 需要文字层，复杂排版和图片可能丢失。")
            case .subtitles:
                Label("字幕转时间轴", systemImage: "captions.bubble").font(.headline)
                Text("选择 SRT 或 WebVTT 字幕，按播放顺序整理笔记。")
                    .font(.subheadline).foregroundStyle(.secondary)
                referenceField
                primary("选择字幕", "folder") { picking = true }
            case .video:
                Label("本机转写", systemImage: "waveform").font(.headline)
                languagePicker
                referenceField
                primary("从相册选视频", "photo.on.rectangle") { photos = true }
                Button { picking = true } label: {
                    Label("从文件选音频或视频", systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44)
                }
                hint("选择后会请求语音识别权限。限 30 分钟以内，需系统支持该语言的离线识别。")
            case .link:
                HStack {
                    Label("视频链接", systemImage: "link").font(.headline)
                    Spacer()
                    PasteButton(payloadType: String.self) { strings in
                        link = strings.joined(separator: "\n")
                        editing = false
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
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
        }
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "lock").accessibilityHidden(true)
            Text("文档和录音留在本机。仅链接解析、下载来源文件时需要网络。笔记可编辑，支持导出 .md 文件。")
        }
        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
    }

    private var languagePicker: some View {
        HStack {
            Text("语音或字幕语言").font(.subheadline)
            Spacer()
            Picker("识别语言", selection: $language) {
                Text("普通话").tag("zh-CN")
                Text("粤语").tag("zh-HK")
                Text("英语").tag("en-US")
                Text("日语").tag("ja-JP")
            }.labelsHidden()
        }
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
            HStack {
                Text(verbatim: session.title).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(session.draft.count) 字符").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            TextEditor(text: $session.draft)
                .focused($editing)
                .font(.system(.subheadline, design: .monospaced))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .scrollContentBackground(.hidden)
                .frame(height: 300).padding(10)
                .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 15))
                .privacySensitive()
                .accessibilityIdentifier("notes-editor")
            if session.beforeSummary != nil {
                Button("恢复生成前的原文") { undoSummary = true }
                hint("摘要由设备端模型生成，可能有误。请与原文核对。")
            } else if session.modelReady {
                Button { editing = false; session.summarize() } label: {
                    Label("生成本机摘要", systemImage: "sparkles").frame(minHeight: 44)
                }.disabled(session.draft.isEmpty)
            } else {
                hint("本机摘要需要 iOS 26 和可用的 Apple 智能设备端模型。")
            }
            primary("导出 Markdown", "square.and.arrow.up") { session.export() }
                .disabled(session.draft.isEmpty)
                .accessibilityIdentifier("notes-export")
        }
        hint("当前笔记只在本页保留。返回工具页前，请先存到「文件」或分享。")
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
