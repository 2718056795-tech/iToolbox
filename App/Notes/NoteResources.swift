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
    @Published var language = "zh-CN" {
        didSet {
            if oldValue != language {
                queryID = nil
                speech = nil
                failure = nil
            }
        }
    }
    @Published var summary = SummaryAvailability.current
    @Published private(set) var speech: ModernSpeech.Status?
    @Published private(set) var installing = false
    @Published private(set) var progress: Progress?
    @Published private(set) var failure: String?
    private var queryID: UUID?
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
        if installing || speech == .downloading {
            return "请保持网络连接，下载和安装由系统管理。"
        }
        switch speech {
        case .installed: return "语音包已安装。转写在本机分段进行，系统识别中断时可尝试离线听写。语音包由系统管理。"
        case .supported: return "下载语音包需要网络，建议使用 Wi-Fi。安装后可离线转写，无需开启 Apple 智能。"
        case .unavailable:
            return "系统未提供可在此下载的语音包。请在「设置 → 通用 → 键盘」开启听写并选择相应语言。转写时会检查离线识别权限和语言支持。"
        default: return "正在查询所选语言的本机资源。"
        }
    }

    func refresh() async {
        summary = .current
        guard !installing else { return }
        await checkSpeech()
    }

    private func checkSpeech() async {
        // The underlying editor and the sheet can query the same locale.
        // An older result must not overwrite a refresh or a completed install.
        guard !Task.isCancelled else { return }
        let key = UUID()
        queryID = key
        lastCheck = .now
        let result = await ModernSpeech.status(locale: locale)
        guard queryID == key else { return }
        queryID = nil
        guard !Task.isCancelled, !installing else { return }
        speech = result
        if result == .installed { failure = nil }
    }

    func followDownload() async {
        // The system can continue a download after the original request ends.
        // Check only while the picker is visible, for up to three minutes.
        for _ in 0..<36 {
            guard speech == .downloading, !installing else { return }
            do { try await Task.sleep(for: .seconds(5)) }
            catch { return }
            guard !Task.isCancelled, speech == .downloading, !installing else { return }
            if queryID == nil, lastCheck.duration(to: .now) >= .seconds(4) { await checkSpeech() }
        }
    }

    func install() {
        guard !installing, speech == .supported else { return }
        queryID = nil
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

    var body: some View {
        HStack {
            Text("识别语言").font(.subheadline)
            Spacer()
            Picker("识别语言", selection: $resources.language) {
                ForEach(NoteResources.languages, id: \.0) { item in
                    Text(item.1).tag(item.0)
                }
            }
            .labelsHidden()
            .disabled(resources.installing)
            .accessibilityIdentifier("notes-speech-language")
        }
        .task(id: phase == .active && resources.speech == .downloading && !resources.installing) {
            if phase == .active { await resources.followDownload() }
        }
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
                                    ProgressView(progress).labelsHidden()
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
