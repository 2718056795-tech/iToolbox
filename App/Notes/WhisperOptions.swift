import SwiftUI

/// A speech model is always optional. Opening a note never starts a download.
enum TranscriptionMode: String, CaseIterable, Sendable {
    case automatic = "自动", apple = "系统", whisper = "Whisper"
}

struct SpeechRoute: Sendable {
    let mode: TranscriptionMode
    let model: URL?
    static let system = SpeechRoute(mode: .apple, model: nil)

    func context() async throws -> WhisperEngine? {
        guard mode != .apple, let model else { return nil }
        do {
            // Never hand externally supplied or unverified model bytes to C++.
            try await WhisperModelFile.check(model)
            return WhisperEngine(modelURL: model)
        } catch {
            try Task.checkCancellation()
            if mode == .automatic { return nil }
            throw MediaFailure("Whisper 模型校验失败，请在「摘要与语音包」中重新导入。")
        }
    }
}

@MainActor
final class WhisperAssets: ObservableObject {
    static let shared = WhisperAssets()
    @Published private(set) var installed: URL?
    @Published private(set) var state = ""
    @Published private(set) var progress: Progress?
    @Published private(set) var issue: String?
    @Published var mode = TranscriptionMode.automatic
    private var task: Task<Void, Never>?
    private var checked = false

    var working: Bool { !state.isEmpty }
    var ready: Bool { installed != nil }
    var badge: String {
        if working { return state }
        return ready ? "已安装" : "约 190 MB"
    }

    func route(for language: String) -> SpeechRoute {
        guard ready, language.replacingOccurrences(of: "_", with: "-") != "zh-HK" else { return .system }
        return SpeechRoute(mode: mode, model: installed)
    }

    private func folder() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        var url = root.appendingPathComponent("OfflineSpeech", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
        return url
    }

    func checkIfNeeded(force: Bool = false) async {
        guard !working, force || !checked else { return }
        guard let directory = try? folder() else { return }
        let file = directory.appendingPathComponent(WhisperModelFile.name)
        guard FileManager.default.fileExists(atPath: file.path) else {
            installed = nil
            checked = true
            return
        }
        state = "正在校验"
        defer { state = "" }
        do {
            try await WhisperModelFile.check(file)
            installed = file
            checked = true
            issue = nil
        } catch {
            if !Task.isCancelled {
                installed = nil
                issue = "已保存的模型未通过校验，请重新下载或导入。"
                checked = true
            }
        }
    }

    func install(from item: ImportItem? = nil) {
        guard !working, !ready else { return }
        issue = nil
        state = item == nil ? "正在下载" : "正在导入"
        task = Task {
            defer { state = ""; progress = nil; task = nil }
            do {
                try Task.checkCancellation()
                let directory = try folder()
                let staging = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let files = FileManager.default
                try files.createDirectory(at: staging, withIntermediateDirectories: false)
                defer { try? files.removeItem(at: staging) }
                let input: URL
                if let item {
                    input = try await item.copy(into: staging).url
                } else {
                    input = staging.appendingPathComponent(WhisperModelFile.name)
                    let tracker = Progress(totalUnitCount: WhisperModelFile.bytes)
                    progress = tracker
                    try await WhisperModelDownload.fetch(into: input, progress: tracker)
                }
                try Task.checkCancellation()
                state = "正在校验"
                let tracker = Progress(totalUnitCount: WhisperModelFile.bytes)
                progress = tracker
                try await WhisperModelFile.check(input, progress: tracker)
                try Task.checkCancellation()
                let target = directory.appendingPathComponent(WhisperModelFile.name)
                if files.fileExists(atPath: target.path) {
                    _ = try files.replaceItemAt(target, withItemAt: input)
                } else {
                    try files.moveItem(at: input, to: target)
                }
                installed = target
                checked = true
                mode = .automatic
            } catch {
                if !Task.isCancelled && !(error is CancellationError) {
                    issue = (error as? WhisperModelFile.Issue)?.localizedDescription
                        ?? (error as? ImportFailure)?.localizedDescription
                        ?? WhisperModelFile.Issue.storage.localizedDescription
                }
            }
        }
    }

    func cancel() {
        task?.cancel()
        progress?.cancel()
    }

    func remove() {
        guard let installed, !working else { return }
        do {
            if FileManager.default.fileExists(atPath: installed.path) {
                try FileManager.default.removeItem(at: installed)
            }
            self.installed = nil
            issue = nil
            mode = .automatic
        } catch { issue = "未能删除模型，请稍后再试。" }
    }
}

struct WhisperOptions: View {
    @ObservedObject var assets: WhisperAssets
    let cantonese: Bool
    @State private var route: ImportRoute?
    @State private var importIssue: String?
    @State private var deleting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Panel {
            ResponsiveRow {
                Label("Whisper", systemImage: "waveform.circle").font(.headline)
                Spacer(minLength: 0)
                Text(assets.badge).font(.subheadline.weight(.medium)).monospacedDigit()
                    .foregroundStyle(assets.ready ? Color.toolboxTint : Color.secondary)
                    .accessibilityIdentifier("whisper-status")
            }
            Text("Small 多语种模型 · 在本机转写普通话、英语和日语，无需 Apple 智能。")
                .font(.subheadline).foregroundStyle(.secondary)
            if cantonese {
                Text("粤语使用系统语音包。").font(.footnote).foregroundStyle(.secondary)
            }
            if assets.working {
                if let progress = assets.progress {
                    ProgressView(progress).labelsHidden()
                        .accessibilityIdentifier("whisper-progress")
                } else { ProgressView().frame(maxWidth: .infinity) }
                if assets.state != "正在校验" {
                    Button("取消") { assets.cancel() }.frame(minHeight: 44)
                }
            } else if assets.ready {
                if !cantonese {
                    Picker("转写方式", selection: $assets.mode) {
                        ForEach(TranscriptionMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("whisper-mode")
                    Text(explanation).font(.footnote).foregroundStyle(.secondary)
                }
                Button(role: .destructive) { deleting = true } label: {
                    Label("删除模型", systemImage: "trash").font(.subheadline).frame(minHeight: 44)
                }
                .accessibilityIdentifier("whisper-delete")
            } else {
                Text("从 Hugging Face 下载，建议使用 Wi-Fi。也可在电脑下载后，从文件夹选取 .bin 文件。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { assets.install() } label: {
                    Label("下载模型 · 190 MB", systemImage: "arrow.down.circle")
                        .foregroundStyle(Color.black.opacity(0.85)).font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .tint(Color.toolboxGlow).controlSize(.large)
                .accessibilityIdentifier("whisper-download")
                ResponsiveRow {
                    Button { route = .folder } label: {
                        Label("从文件夹导入", systemImage: "folder").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("whisper-import")
                    Spacer(minLength: 4)
                    ShareLink(item: WhisperModelFile.remote) {
                        Label("分享链接", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                    }
                }
                .font(.subheadline.weight(.medium))
                Text(verbatim: WhisperModelFile.name).font(.caption.monospaced())
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let error = importIssue ?? assets.issue {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(.orange)
                    .accessibilityIdentifier("whisper-issue")
            }
        }
        .modifier(DocumentImport(route: $route, format: .whisperModel, multiple: false, issue: $importIssue) { items in
            guard let file = items.first, items.count == 1 else {
                importIssue = "请只选一份模型文件。"
                return
            }
            importIssue = nil
            assets.install(from: file)
        })
        .onChange(of: assets.working) { _, active in if active { importIssue = nil } }
        .confirmationDialog("删除约 190 MB 的本机模型？不会删除笔记或系统语音包。", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除 Whisper 模型", role: .destructive) { assets.remove() }
            Button("取消", role: .cancel) {}
        }
        .sensoryFeedback(.success, trigger: assets.ready) { _, ready in ready && !reduceMotion }
    }

    private var explanation: String {
        switch assets.mode {
        case .automatic: return "优先使用已安装的系统语音包，缺包或转写中断时用 Whisper 补齐。"
        case .apple: return "只用系统语音包或系统离线听写。"
        case .whisper: return "全程在本机使用 Whisper，较耗电，长视频请保持前台。"
        }
    }
}
