import SwiftUI

/// A speech model is always optional. Opening a note never starts a download.
enum TranscriptionMode: String, CaseIterable, Sendable {
    case automatic = "自动", apple = "系统", whisper = "Whisper"
}

/// Keep directory coordination, verification and publication independent of
/// the UI executor. This is a structured call so cancellation reaches every
/// read and the URLSession task. The actor never retains the import grant.
private actor ModelInstaller {
    func install(_ item: ImportItem?, in storage: WhisperStore, download: Progress?,
                 checking: @MainActor @Sendable () -> Void) async throws {
        try Task.checkCancellation()
        try storage.beginInstall()
        defer { try? storage.finishInstall() }
        let input: URL
        if let item {
            ImportTrace.mark("whisper-copy")
            input = try await item.copy(into: storage.staging).url
            ImportTrace.mark("whisper-copied")
        } else if let download {
            input = storage.staging.appendingPathComponent(WhisperModelFile.name)
            try await WhisperModelDownload.fetch(into: input, progress: download)
        } else {
            throw WhisperModelFile.Issue.storage
        }
        try Task.checkCancellation()
        await checking()
        ImportTrace.mark("whisper-check")
        // Streaming validation checks cancellation on each chunk. No KVO
        // notifications to the main run loop while processing model bytes.
        try await WhisperModelFile.check(input)
        try Task.checkCancellation()
        ImportTrace.mark("whisper-verified")
        try storage.publishVerifiedCopy(input)
        ImportTrace.mark("whisper-published")
    }
}

struct SpeechRoute: Sendable {
    let mode: TranscriptionMode
    let model: URL?
    static let system = SpeechRoute(mode: .apple, model: nil)

    func context() async throws -> WhisperEngine? {
        guard mode != .apple, let model else { return nil }
        do {
            // Never hand externally supplied or unverified model bytes to C++.
            try await WhisperModelVerification.confirm(model)
            let engine = WhisperEngine(modelURL: model)
            if mode == .whisper { try await engine.prepare() }
            return engine
        } catch {
            try Task.checkCancellation()
            if mode == .automatic { return nil }
            throw MediaFailure("Whisper 模型校验失败，请在「摘要与语音包」中重新导入。")
        }
    }
}

/// Re-hash only when the installed file's size or modification time changes.
/// The first check in a process still reads every byte before C++ sees the model.
private enum WhisperModelVerification {
    private static let lock = NSLock()
    private static var confirmed: (path: String, size: Int, modified: Date)?

    static func confirm(_ file: URL) async throws {
        let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let stamp = (file.path, values.fileSize ?? -1, values.contentModificationDate ?? .distantPast)
        lock.lock()
        let cached = confirmed
        lock.unlock()
        if let cached, cached.path == stamp.0, cached.size == stamp.1, cached.modified == stamp.2 { return }
        try await WhisperModelFile.check(file)
        lock.lock()
        confirmed = stamp
        lock.unlock()
    }
}

@MainActor
final class WhisperAssets: ObservableObject {
    static let shared = WhisperAssets()
    @Published private(set) var installed: URL?
    @Published private(set) var hasSavedFile = false
    @Published private(set) var state = ""
    @Published private(set) var progress: Progress?
    @Published private(set) var issue: String?
    @Published var mode = TranscriptionMode.automatic
    private var task: Task<Void, Never>?
    private let installer = ModelInstaller()
    private var checked = false
    private init() {}

    var working: Bool { !state.isEmpty }
    var ready: Bool { installed != nil }
    var canCancel: Bool { task != nil }
    var badge: String {
        if working { return state }
        if !ready && hasSavedFile { return checked ? "校验失败" : "待校验" }
        return ready ? "已安装" : "约 190 MB"
    }

    func route(for language: String) -> SpeechRoute {
        guard ready, language.replacingOccurrences(of: "_", with: "-") != "zh-HK" else { return .system }
        return SpeechRoute(mode: mode, model: installed)
    }

    private func store() throws -> WhisperStore {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return try WhisperStore(applicationSupport: root)
    }

    func checkIfNeeded(force: Bool = false) async {
        guard !working, !Task.isCancelled, force || !checked else { return }
        guard let storage = try? store() else {
            issue = WhisperModelFile.Issue.storage.localizedDescription
            return
        }
        try? storage.recoverInterruptedInstall()
        hasSavedFile = storage.hasFile
        guard hasSavedFile else {
            installed = nil
            checked = true
            return
        }
        state = "正在校验"
        defer { state = "" }
        do {
            try await WhisperModelFile.check(storage.model)
            try Task.checkCancellation()
            installed = storage.model
            checked = true
            issue = nil
        } catch {
            if !Task.isCancelled {
                installed = nil
                hasSavedFile = storage.hasFile
                issue = "模型未通过校验，请重新下载或导入。"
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
                let storage = try store()
                defer { hasSavedFile = storage.hasFile }
                let download = item == nil ? Progress.discreteProgress(totalUnitCount: WhisperModelFile.bytes) : nil
                progress = download
                try await installer.install(item, in: storage, download: download) { [self] in
                    progress = nil
                    state = "正在校验"
                }
                installed = storage.model
                checked = true
                mode = .automatic
                ImportTrace.mark("whisper-ready")
            } catch {
                ImportTrace.mark("whisper-stopped")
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
        guard hasSavedFile, !working else { return }
        do {
            let storage = try store()
            if storage.hasFile { try storage.removeModel() }
            hasSavedFile = false
            installed = nil
            checked = true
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
                    WorkProgressView(progress: progress)
                        .accessibilityIdentifier("whisper-progress")
                } else { ProgressView().frame(maxWidth: .infinity) }
                if assets.canCancel {
                    Button("取消") { assets.cancel() }.frame(minHeight: 44)
                }
            } else if assets.ready {
                if !cantonese {
                    GlassTabs("转写方式", selection: $assets.mode, options: TranscriptionMode.allCases,
                              title: { $0.rawValue })
                        .accessibilityIdentifier("whisper-mode")
                    Text(explanation).font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("从 Hugging Face 下载，建议使用 Wi-Fi。也可在电脑下载后，从文件夹选取 .bin 文件。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { assets.install() } label: {
                    Label("下载模型 · 190 MB", systemImage: "arrow.down.circle")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .toolboxProminent().buttonBorderShape(.capsule)
                .controlSize(.large)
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
            if assets.hasSavedFile && !assets.working {
                Button(role: .destructive) { deleting = true } label: {
                    Label(assets.ready ? "删除模型" : "删除模型文件", systemImage: "trash")
                        .font(.subheadline).frame(minHeight: 44)
                }
                .accessibilityIdentifier("whisper-delete")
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
        .confirmationDialog("删除本机的 Whisper 模型文件？不会删除笔记或系统语音包。", isPresented: $deleting, titleVisibility: .visible) {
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
