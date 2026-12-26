import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

enum SummaryAvailability: Equatable {
    case ready, system, device, disabled, preparing, language, unavailable

    static var current: Self {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-itb-ineligible-fixture") { return .device }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available: return model.supportsLocale(Locale(identifier: "zh-Hans")) ? .ready : .language
            case .unavailable(.deviceNotEligible): return .device
            case .unavailable(.appleIntelligenceNotEnabled): return .disabled
            case .unavailable(.modelNotReady): return .preparing
            default: return .unavailable
            }
        }
        #endif
        return .system
    }

    var title: String {
        switch self {
        case .ready: return "系统报告可用"
        case .system: return "需要 iOS 26 或更高版本"
        case .device: return "系统未提供模型"
        case .disabled: return "Apple 智能未开启"
        case .preparing: return "模型尚未就绪"
        case .language: return "暂不支持简体中文摘要"
        case .unavailable: return "当前不可用"
        }
    }

    var help: String {
        switch self {
        case .ready: return "生成本机摘要时优先使用系统模型。如未能生成，会自动改用离线摘录。"
        case .system: return "系统生成式摘要需要 iOS 26 或更高版本，以及支持 Apple 智能的 iPhone。"
        case .device: return "系统未向本应用提供生成模型。可在「设置 → Apple 智能与 Siri」检查可用性。安装语音包只影响转写。"
        case .disabled: return "前往「设置 → Apple 智能与 Siri」开启 Apple 智能。能否开启取决于机型、语言和地区。"
        case .preparing: return "请连接电源和 Wi-Fi，在「设置 → Apple 智能与 Siri」查看模型状态。系统准备好后再检查。"
        case .language: return "请检查系统版本和 Apple 智能支持的语言。原文仍可编辑和导出。"
        case .unavailable: return "请在「设置 → Apple 智能与 Siri」中检查可用性，随后重新检查。"
        }
    }
}

@MainActor
final class NoteResources: ObservableObject {
    @Published private(set) var language = "zh-CN"
    @Published var summary = SummaryAvailability.current
    @Published private(set) var speech: ModernSpeech.Status?
    @Published private(set) var installing = false
    @Published private(set) var progress: Progress?
    @Published private(set) var failure: String?
    private var query: (id: UUID, task: Task<Void, Never>)?
    private var lastCheck = ContinuousClock.now
    var locale: Locale { Locale(identifier: language) }
    static let languages = [("zh-CN", "普通话"), ("zh-HK", "粤语"), ("en-US", "英语"), ("ja-JP", "日语")]
    var languageTitle: String { Self.languages.first { $0.0 == language }?.1 ?? language }

    var speechTitle: String {
        if installing { return "正在安装" }
        switch speech {
        case .installed: return "已安装"
        case .supported: return "可下载"
        case .downloading: return "系统正在下载"
        case .unavailable: return "未提供下载"
        case nil: return "正在检查"
        }
    }

    var speechHelp: String {
        if #unavailable(iOS 26.0) {
            return "此版本的系统语音包需在「设置 → 通用 → 键盘」中管理。也可安装 Whisper，在本机转写普通话、英语和日语。"
        }
        if installing || speech == .downloading {
            return "请保持网络连接，下载和安装由系统管理。"
        }
        switch speech {
        case .installed: return "语音包已安装。转写在本机分段进行，系统识别中断时可尝试离线听写。语音包由系统管理。"
        case .supported: return "下载语音包需要网络，建议使用 Wi-Fi。安装后可离线转写，无需开启 Apple 智能。"
        case .unavailable:
            return "系统未提供可在此下载的语音包。可在「设置 → 通用 → 键盘」检查离线听写，或为普通话、英语和日语安装 Whisper。"
        default: return "正在查询所选语言的本机资源。"
        }
    }

    func refresh() async {
        summary = .current
        guard !installing else { return }
        await checkSpeech()
    }

    func selectLanguage(_ identifier: String) {
        guard !installing, language != identifier else { return }
        cancelQuery()
        speech = nil
        failure = nil
        language = identifier
    }

    private func cancelQuery() {
        query?.task.cancel()
        query = nil
    }

    private func checkSpeech() async {
        guard !Task.isCancelled, !installing else { return }
        if let query {
            await query.task.value
            return
        }
        // The source page and resources sheet share the same status request.
        // Dismissing either view should not discard it for the other one.
        let key = UUID()
        let requested = locale
        lastCheck = .now
        let task = Task { [weak self] in
            let result = await ModernSpeech.status(locale: requested)
            guard let self, self.query?.id == key else { return }
            self.query = nil
            guard !Task.isCancelled, !self.installing else { return }
            self.speech = result
            if result == .installed { self.failure = nil }
        }
        query = (key, task)
        await task.value
    }

    func followDownload() async {
        // The system can continue a download after the original request ends.
        // Check only while the picker is visible, for up to three minutes.
        for _ in 0..<36 {
            guard speech == .downloading, !installing else { return }
            do { try await Task.sleep(for: .seconds(5)) }
            catch { return }
            guard !Task.isCancelled, speech == .downloading, !installing else { return }
            if query == nil, lastCheck.duration(to: .now) >= .seconds(4) { await checkSpeech() }
        }
    }

    func install() {
        guard !installing, speech == .supported else { return }
        cancelQuery()
        let requested = locale
        failure = nil
        installing = true
        // The system owns the download. Closing this sheet does not start a
        // second request or change the selected language during installation.
        Task {
            do {
                try await ModernSpeech.install(locale: requested) { [weak self] tracker in
                    self?.progress = tracker
                }
            } catch {
                failure = error.localizedDescription
            }
            installing = false
            progress = nil
            await refresh()
        }
    }
}

struct NoteLanguagePicker: View {
    @ObservedObject var resources: NoteResources
    @Environment(\.scenePhase) private var phase
    @State private var choosingLanguage = false

    var body: some View {
        Button { choosingLanguage = true } label: {
            ResponsiveRow {
                Text("识别语言").font(.subheadline).foregroundStyle(.primary)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text(resources.languageTitle).foregroundStyle(Color.toolboxTint)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(resources.installing)
        .accessibilityLabel("识别语言")
        .accessibilityValue(resources.languageTitle)
        .accessibilityIdentifier("notes-speech-language")
        .sheet(isPresented: $choosingLanguage) { languageChoices }
        .task(id: phase == .active && resources.speech == .downloading && !resources.installing) {
            if phase == .active { await resources.followDownload() }
        }
    }

    private var languageChoices: some View {
        NavigationStack {
            List {
                ForEach(NoteResources.languages, id: \.0) { item in
                    let selected = resources.language == item.0
                    Button {
                        resources.selectLanguage(item.0)
                        choosingLanguage = false
                    } label: {
                        HStack {
                            Text(item.1).foregroundStyle(.primary)
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark").foregroundStyle(Color.toolboxTint)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("notes-speech-language-\(item.0)")
                }
            }
            .disabled(resources.installing)
            .navigationTitle("识别语言")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { choosingLanguage = false }
                }
            }
        }
        .tint(Color.toolboxTint)
        .presentationDetents([.medium, .large])
    }
}

struct NoteResourcesView: View {
    @ObservedObject var resources: NoteResources
    let extract: (() -> Void)?
    let resuming: Bool
    let focusWhisper: Bool
    @ObservedObject var assets: WhisperAssets
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var check = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if focusWhisper {
                        WhisperOptions(assets: assets, cantonese: resources.language == "zh-HK")
                    }
                    Panel {
                        status("离线摘要", "text.quote", "可用", ready: true, id: "notes-offline-status")
                        Text("从原文中选出最多 5 条重点，保留时间戳。无需 Apple 智能或语音包。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let extract {
                            Button {
                                dismiss()
                                extract()
                            } label: {
                                Label("提取原文要点", systemImage: "text.badge.checkmark")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .accessibilityIdentifier("notes-resource-extract")
                        } else {
                            Text("在笔记编辑页点「生成本机摘要」即可使用。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Divider()
                        status("Apple 智能", "sparkles", resources.summary.title,
                               ready: resources.summary == .ready, id: "notes-ai-status")
                        Text(resources.summary.help)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Panel {
                        status("离线语音包", "waveform", resources.speechTitle,
                               ready: resources.speech == .installed, id: "notes-speech-status")
                        NoteLanguagePicker(resources: resources)
                            .disabled(resuming)
                        if resuming {
                            Text("重试仍使用\(resources.languageTitle)。切换语言请先保存已有内容，再新建笔记。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Text(resources.speechHelp).font(.subheadline).foregroundStyle(.secondary)
                        if resources.installing {
                            Group {
                                if let progress = resources.progress {
                                    WorkProgressView(progress: progress)
                                } else { ProgressView().frame(maxWidth: .infinity) }
                            }
                            .accessibilityIdentifier("notes-speech-downloading")
                        } else if resources.speech == .downloading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else if resources.speech == .supported {
                            Button { resources.install() } label: {
                                Label("下载语音包", systemImage: "arrow.down.circle")
                                    .foregroundStyle(Color.black.opacity(0.85))
                                    .font(.body.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 24)
                            }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                            .tint(Color.toolboxGlow).controlSize(.large)
                            .accessibilityIdentifier("notes-speech-download")
                        }
                        if let failure = resources.failure {
                            Label(failure, systemImage: "exclamationmark.circle")
                                .font(.subheadline).foregroundStyle(.orange)
                        }
                    }
                    if !focusWhisper {
                        WhisperOptions(assets: assets, cantonese: resources.language == "zh-HK")
                    }
                    Label("摘要和转写均在设备上处理，原文不会上传。", systemImage: "lock")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                    Button { check += 1 } label: {
                        Label("重新检查", systemImage: "arrow.clockwise").frame(minHeight: 44)
                    }
                    .disabled(resources.installing)
                    .accessibilityIdentifier("notes-resources-refresh")
                }
                .padding(16)
            }
            .background(ToolboxBackdrop())
            .navigationTitle("摘要与语音包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("notes-resources-close")
                }
            }
        }
        .tint(Color.toolboxTint)
        .task(id: "\(resources.language)-\(check)") { await resources.refresh() }
        .task(id: check) { await assets.checkIfNeeded(force: check > 0) }
        .onChange(of: phase) { _, phase in if phase == .active { check += 1 } }
    }

    private func status(_ title: String, _ icon: String, _ state: String, ready: Bool, id: String) -> some View {
        ResponsiveRow {
            Label(title, systemImage: icon).font(.headline).fixedSize()
            Spacer(minLength: 0)
            Text(state)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ready ? Color.toolboxTint : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
        }
    }
}
