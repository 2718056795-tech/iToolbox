import NaturalLanguage
import SwiftUI
import Translation

@available(iOS 18.0, *)
struct BilingualSubtitlePanel: View {
    @ObservedObject var session: NotesSession
    let dismissKeyboard: () -> Void

    private struct Job {
        let id = UUID()
        let configuration: TranslationSession.Configuration
    }

    private enum Readiness: Equatable {
        case checking, unsupported, unavailable, download, installed, simulator
    }

    @State private var expanded = false
    @State private var languages = ["zh-Hans", "en"]
    @State private var loadedLanguages = false
    @State private var source = "en"
    @State private var target = "zh-Hans"
    @State private var readiness = Readiness.checking
    @State private var checkedPair: String?
    @State private var job: Job?
    @State private var issue: String?
    @State private var result = BilingualSubtitles()
    @State private var page = 0
    @State private var confirmingReset = false
    private let pageSize = 4
    private var count: Int { result.cues.count }
    private var complete: Bool { count == session.captions.count }
    private var pair: String { source + "/" + target }
    private var currentReadiness: Readiness { checkedPair == pair ? readiness : .checking }

    var body: some View {
        let request = job
        Panel {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    if loadedLanguages && currentReadiness != .simulator && currentReadiness != .unavailable {
                        settings
                    }
                    translationControls
                    if let issue {
                        Text(issue).font(.footnote).foregroundStyle(.secondary)
                    }
                    if count > 0 { preview }
                }
                .padding(.top, 8)
            } label: {
                Label("双语字幕", systemImage: "captions.bubble")
                    .font(.headline).frame(minHeight: 44)
                    .accessibilityIdentifier("notes-bilingual")
            }
        }
        .task(id: expanded ? pair : nil) {
            guard expanded, job == nil else { return }
            await checkLanguages()
        }
        .translationTask(request?.configuration) { translator in
            if let request { await translate(using: translator, id: request.id) }
        }
        .onChange(of: expanded) { if expanded { dismissKeyboard() } }
        .onChange(of: pair) { issue = nil }
        .onDisappear { if job != nil { pause() } }
        .confirmationDialog("更换语言会清除本次译文。原字幕和笔记会保留。", isPresented: $confirmingReset,
                            titleVisibility: .visible) {
            Button("清除译文并更换", role: .destructive) {
                result = BilingualSubtitles()
                issue = nil
                page = 0
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var settings: some View {
        VStack(spacing: 4) {
            languagePicker("原文语言", selection: $source)
            languagePicker("译文语言", selection: $target)
            if count == 0 {
                Button {
                    (source, target) = (target, source)
                } label: {
                    Label("交换语言", systemImage: "arrow.up.arrow.down").frame(minHeight: 44)
                }
                .disabled(job != nil || !loadedLanguages)
            } else if job == nil {
                Button("更换语言") { confirmingReset = true }.frame(minHeight: 44)
            }
        }
        .font(.subheadline)
    }

    private func languagePicker(_ title: String, selection: Binding<String>) -> some View {
        ResponsiveRow {
            Text(title)
            Spacer(minLength: 4)
            Picker(title, selection: selection) {
                ForEach(languages, id: \.self) { code in
                    Text(Locale(identifier: "zh-Hans").localizedString(forIdentifier: code) ?? code).tag(code)
                }
            }
            .labelsHidden().pickerStyle(.menu)
            .frame(minHeight: 44)
            .disabled(job != nil || count > 0 || !loadedLanguages)
        }
    }

    @ViewBuilder private var translationControls: some View {
        if job != nil {
            ProgressView(value: Double(count), total: Double(session.captions.count)) {
                Text(currentReadiness == .download ? "正在准备翻译语言包…" : "已翻译 \(count) / \(session.captions.count) 条")
                    .monospacedDigit().font(.subheadline)
            }
            Button("取消") { pause() }.frame(maxWidth: .infinity, minHeight: 44)
        } else if !complete {
            switch currentReadiness {
            case .simulator:
                Text("模拟器不支持系统翻译，请在 iPhone 上检查语言包。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("notes-translation-unavailable")
            case .unavailable:
                Text("此设备未提供系统翻译语言。原字幕仍可导出为 SRT。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("notes-translation-unavailable")
            case .checking:
                ProgressView("正在检查翻译语言包…")
            case .unsupported:
                Text(source == target ? "请选择不同的原文和译文语言。" : "系统不支持这组翻译语言，请更换语言。")
                    .font(.footnote).foregroundStyle(.secondary)
            case .download, .installed:
                Text(currentReadiness == .download
                     ? "首次使用需联网下载系统翻译语言包。安装后在本机翻译，无需 Apple 智能。"
                     : "语言包已安装。按原字幕逐条离线翻译，不使用笔记中的修改。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    guard checkedPair == pair else { return }
                    issue = nil
                    job = Job(configuration: .init(source: Locale.Language(identifier: source),
                                                   target: Locale.Language(identifier: target)))
                } label: {
                    Label(count > 0 ? "继续翻译" : (currentReadiness == .download ? "下载语言包并翻译" : "翻译字幕"),
                          systemImage: "character.bubble")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .accessibilityIdentifier("notes-translate")
            }
        }
    }

    @ViewBuilder private var preview: some View {
        let captions = result.cues
        let first = max(0, min(page * pageSize, captions.count))
        let last = min(first + pageSize, captions.count)
        Divider()
        Text("第 \(first + 1)–\(last) 条，共 \(count) 条译文").font(.subheadline.bold()).monospacedDigit()
        ForEach(first..<last, id: \.self) { index in
            let cue = captions[index]
            let start = BilingualSubtitles.timestamp(cue.start)
            let end = cue.end.map { " – " + BilingualSubtitles.timestamp($0) } ?? ""
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: start + end).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Text(verbatim: cue.text).font(.subheadline).privacySensitive().textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
        }
        if count > pageSize {
            ResponsiveRow {
                Button("上一页") { page = max(0, page - 1) }.disabled(page == 0).frame(minHeight: 44)
                Spacer()
                Button("下一页") { page = min((count - 1) / pageSize, page + 1) }.disabled(last == count).frame(minHeight: 44)
            }
        }
        if job == nil {
            Text(complete && !session.partialCaptions
                 ? "原文在上，译文在下。请按原片核对时间和译文。"
                 : "仅导出已翻译的片段。文件名会标注「部分字幕」。")
                .font(.footnote).foregroundStyle(.secondary)
            Button { dismissKeyboard(); session.exportSubtitles(bilingual: result.cues) } label: {
                Label("导出双语 SRT", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule)
            .accessibilityIdentifier("notes-export-bilingual")
        }
    }

    private func checkLanguages() async {
        let requestedPair = pair
        #if targetEnvironment(simulator)
        readiness = .simulator
        checkedPair = requestedPair
        #else
        checkedPair = nil
        let availability = LanguageAvailability()
        if !loadedLanguages {
            let supported = await availability.supportedLanguages
            guard !Task.isCancelled, requestedPair == pair else { return }
            let codes = Set(supported.map { language -> String in
                if language.maximalIdentifier.hasPrefix("zh-Hans") { return "zh-Hans" }
                if language.maximalIdentifier.hasPrefix("zh-Hant") { return "zh-Hant" }
                return language.minimalIdentifier
            })
            guard codes.count >= 2 else {
                readiness = .unavailable
                checkedPair = requestedPair
                return
            }
            let common = ["zh-Hans", "zh-Hant", "en", "ja", "ko"]
            languages = common.filter(codes.contains) + codes.subtracting(common).sorted()
            loadedLanguages = true
            let sample = session.captions.prefix(10).map { String($0.text.prefix(100)) }.joined(separator: " ")
            let detected = NLLanguageRecognizer.dominantLanguage(for: sample)?.rawValue
            let chosenSource = detected.flatMap { codes.contains($0) ? $0 : nil }
                ?? (codes.contains(source) ? source : languages[0])
            let preferredTarget = chosenSource.hasPrefix("zh") ? "en" : "zh-Hans"
            let chosenTarget = codes.contains(preferredTarget) && preferredTarget != chosenSource
                ? preferredTarget : (languages.first { $0 != chosenSource } ?? target)
            source = chosenSource
            target = chosenTarget
            guard requestedPair == pair else { return }
        }
        guard source != target else {
            readiness = .unsupported
            checkedPair = requestedPair
            return
        }
        let status = await availability.status(from: Locale.Language(identifier: source),
                                                to: Locale.Language(identifier: target))
        guard !Task.isCancelled, requestedPair == pair else { return }
        switch status {
        case .installed: readiness = .installed
        case .supported: readiness = .download
        case .unsupported: readiness = .unsupported
        @unknown default: readiness = .unsupported
        }
        checkedPair = requestedPair
        #endif
    }

    private func pause() {
        job = nil
        issue = count == 0 ? "翻译已停止。" : "已保留完成的译文，可在本页继续翻译。"
    }

    private func translate(using translator: TranslationSession, id: UUID) async {
        guard job?.id == id else { return }
        do {
            try await translator.prepareTranslation()
            try Task.checkCancellation()
            guard job?.id == id else { return }
            readiness = .installed
            let originals = session.captions
            while count < originals.count {
                let batch = try result.next(in: originals)
                let requests = batch.map { TranslationSession.Request(sourceText: $0.text) }
                let responses = try await translator.translations(from: requests)
                guard job?.id == id else { return }
                try result.append(responses.map(\.targetText), for: batch)
            }
            job = nil
        } catch {
            guard job?.id == id else { return }
            pause()
            if !Task.isCancelled {
                issue = (error as? DocumentMarkdown.Failure)?.errorDescription ??
                    "第 \(count + 1) 条起未完成。请确认翻译语言包和原文语言，再重试。"
            }
        }
    }
}
