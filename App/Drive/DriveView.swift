import SwiftUI
import UIKit

@MainActor
final class DriveModel: ObservableObject {
    @Published var sending: [DriveFile] = []
    @Published var received: [DriveFile] = []
    @Published var saved = Set<UUID>()
    @Published private(set) var pendingClear: DriveClearRequest?
    @Published var clearNotice: String?
    @Published var message: String?
    @Published private(set) var offersNetworkSettings = false
    @Published private(set) var server: DriveServer?
    @Published private(set) var address: String?
    @Published var importIssue: String?
    @Published private(set) var stage = ""
    @Published private(set) var cancelling = false
    var importing: Bool { !stage.isEmpty }
    private var generation = UUID()
    private var selection: Task<Void, Never>?

    #if DEBUG && targetEnvironment(simulator)
    private var exportedFixture: DriveFile?

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        let active = arguments.contains("-itb-drive-active-fixture")
        guard active || arguments.contains("-itb-drive-inbox-fixture") else { return }
        do {
            let bytes = Data("Synthetic transfer".utf8)
            let file = try DriveFile(name: "ITBTransfer.txt", size: bytes.count)
            let upload = try DriveUpload(file: file)
            guard let completed = try upload.append(bytes), try Data(contentsOf: completed.url) == bytes else { return }
            received = [completed]
            if active {
                let copy = try DriveFile(name: completed.name, size: completed.size)
                try FileManager.default.copyItem(at: completed.url, to: copy.url)
                exportedFixture = copy
                saved.insert(completed.id)
                // Exercise the session controls without starting a network listener.
                server = DriveServer(files: []) { _ in }
            }
        } catch { importIssue = error.localizedDescription }
    }
    #endif

    func add(_ items: [ImportItem]) {
        guard server == nil, !importing else {
            importIssue = "请在准备完成、会话停止后再添加文件。"
            return
        }
        guard !items.isEmpty else {
            importIssue = "系统没有返回文件，请重新选择或从「文件」拷贝后粘贴。"
            return
        }
        message = nil
        offersNetworkSettings = false
        importIssue = nil
        stage = "正在准备文件…"
        let existing = sending
        selection = Task { [weak self] in
            let result = await DriveImportBatch.prepare(items, existing: existing) { [weak self] index, name in
                guard self?.cancelling == false else { return }
                self?.stage = "正在准备 \(index) / \(items.count) · \(name)"
            }
            guard let self else { return }
            self.sending.append(contentsOf: result.files)
            self.importIssue = result.issue
            self.stage = ""
            self.cancelling = false
            self.selection = nil
            ImportTrace.mark(result.files.isEmpty ? "drive-failed" : "drive-ready")
        }
    }

    func cancelImport() {
        guard let selection, !cancelling else { return }
        cancelling = true
        stage = "正在取消…"
        selection.cancel()
    }

    func remove(_ file: DriveFile) {
        guard server == nil, !importing else { return }
        sending.removeAll { $0.id == file.id }
    }

    var hasUnsavedFiles: Bool { received.contains { !saved.contains($0.id) } }
    var needsClearConfirmation: Bool { server != nil || hasUnsavedFiles }

    func requestClear(_ action: DriveClearRequest.Action) -> DriveClearRequest.Action? {
        guard !importing else { return nil }
        clearNotice = nil
        if needsClearConfirmation {
            pendingClear = DriveClearRequest(action, received: received.map(\.id), saved: saved)
            return nil
        }
        pendingClear = nil
        clearSession()
        return action
    }

    func cancelClear() {
        pendingClear = nil
    }

    func confirmClear(_ request: DriveClearRequest) -> DriveClearRequest.Action? {
        guard pendingClear?.id == request.id else { return nil }
        pendingClear = nil
        guard !importing else { return nil }
        // Recheck and clear in the same main-actor turn as the button action.
        guard request.covers(received: received.map(\.id), saved: saved) else {
            clearNotice = "确认期间收到新文件，已取消清除。请核对后重试。"
            return nil
        }
        clearSession()
        return request.action
    }

    private func clearSession() {
        if server != nil { stop() }
        sending = []
        received = []
        saved.removeAll()
        message = nil
        importIssue = nil
    }

    func start() {
        guard server == nil, !importing else { return }
        let key = UUID()
        generation = key
        message = nil
        offersNetworkSettings = false
        let service = DriveServer(files: sending) { [weak self] event in
            DispatchQueue.main.async {
                guard let self, self.generation == key else { return }
                switch event {
                case .listening(let address): self.address = address
                case .received(let file, let confirm):
                    self.received.insert(file, at: 0)
                    confirm()
                case .ended(let reason, let offersSettings): self.stop(reason, offersSettings: offersSettings)
                }
            }
        }
        server = service
        service.start()
    }

    func stop(_ reason: String? = nil, offersSettings: Bool = false) {
        guard let server else { return }
        generation = UUID()
        server.stop()
        self.server = nil
        address = nil
        message = reason
        offersNetworkSettings = offersSettings
    }

    deinit {
        selection?.cancel()
    }
}

struct DriveView: View {
    static let canTransfer = PermissionPurpose.has("NSLocalNetworkUsageDescription")
    var downloads: [DownloadedFile] = []
    @State private var loadedDownloads = false
    @StateObject private var drive = DriveModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing: ImportRoute?
    @State private var exporting: DriveFile?
    @State private var pendingRemoval: DriveFile?
    @State private var confirmingClear = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    private let isHosted = FileManager.default.fileExists(atPath: Bundle.main.bundleURL
        .appendingPathComponent("LCAppInfo.plist").path)

    private var hasFiles: Bool { !drive.sending.isEmpty || !drive.received.isEmpty }

    private var showsWorkspaceControls: Bool {
        drive.importing || drive.needsClearConfirmation || (downloads.isEmpty && hasFiles)
    }

    private func clearSession(_ action: DriveClearRequest.Action) {
        if drive.requestClear(action) == .leave { dismiss() }
        confirmingClear = drive.pendingClear != nil
    }

    var body: some View {
        List {
            Section {
                if let server = drive.server {
                    if let address = drive.address {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("在同一 Wi-Fi 的浏览器打开", systemImage: "wifi")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.toolboxDetail)
                            Text(verbatim: address).font(.headline.monospaced()).textSelection(.enabled)
                                .privacySensitive()
                            Divider()
                            HStack(alignment: .firstTextBaseline) {
                                Text("访问码").font(.subheadline).foregroundStyle(Color.toolboxDetail)
                                Spacer()
                                Text(verbatim: server.pin)
                                    .font(.title2.bold().monospacedDigit())
                                    .tracking(2)
                                    .foregroundStyle(Color.toolboxTint)
                                    .privacySensitive()
                            }
                            ResponsiveRow {
                                Text("自动停止倒计时")
                                Text(server.deadline, style: .timer).monospacedDigit()
                            }
                            .font(.footnote).foregroundStyle(Color.toolboxDetail)
                        }
                        .padding(14)
                        .background(Color.toolboxWell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .listRowSeparator(.hidden)
                    } else {
                        ProgressView("正在打开临时会话…")
                    }
                    Button(role: .destructive) { drive.stop("会话已停止。") } label: {
                        Label("停止传输", systemImage: "stop.circle.fill")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                } else {
                    Text(drive.sending.isEmpty ? "本次只接收。选中文件后，电脑也可下载。" :
                            "开启后，电脑可下载所选的 \(drive.sending.count) 个文件。")
                        .font(.subheadline).foregroundStyle(Color.toolboxDetail)
                        .listRowSeparator(.hidden)
                    Button {
                        importing = nil
                        drive.start()
                    } label: {
                        Label("开启临时会话", systemImage: "personalhotspot")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 24)
                    }
                    .toolboxProminent()
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .disabled(drive.importing)
                    .listRowSeparator(.hidden)
                }
                if let message = drive.message {
                    Text(message).font(.subheadline).foregroundStyle(.secondary)
                }
                if drive.offersNetworkSettings, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Button { openURL(settings) } label: {
                        Label(isHosted ? "打开宿主应用设置" : "打开应用设置", systemImage: "gearshape")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                }
            } footer: {
                Text("仅在可信的 Wi-Fi 下使用。HTTP 未加密，同网段知道访问码的设备可传输文件。会话 10 分钟后自动结束，离开此页或进入后台也会停止。")
            }

            Section {
                if drive.importIssue != nil {
                    ImportNotice(message: $drive.importIssue)
                        .buttonStyle(.borderless).listRowSeparator(.hidden)
                }
                if drive.importing {
                    HStack {
                        ProgressView()
                        Text(drive.stage).privacySensitive().font(.subheadline)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("取消") { drive.cancelImport() }
                            .frame(minWidth: 44, minHeight: 44).disabled(drive.cancelling)
                    }
                } else if drive.server == nil {
                    selectionControls
                }
                if !drive.sending.isEmpty {
                    let bytes = drive.sending.reduce(0) { $0 + $1.size }
                    let total = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                    Label("已选 \(drive.sending.count) 个文件 · \(total)", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Color.toolboxTint)
                        .accessibilityIdentifier("drive-summary")
                }
                ForEach(drive.sending) { file in
                    row(file) {
                        Button(role: .destructive) {
                            drive.remove(file)
                        } label: {
                            Image(systemName: "minus.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("取消共享")
                        .disabled(drive.server != nil || drive.importing)
                    }
                }
                if drive.server != nil && drive.sending.isEmpty {
                    Text("本次只接收文件").foregroundStyle(.secondary)
                }
            } header: {
                Text("允许浏览器下载")
            } footer: {
                Text("开启前选好文件，停止后可更改。每个文件最多 64 MiB，每个方向最多 32 个、共 256 MiB。")
            }

            Section {
                if drive.received.isEmpty {
                    Text("还没有收到文件").foregroundStyle(.secondary)
                }
                ForEach(drive.received) { file in
                    row(file) {
                        Button {
                            exporting = file
                        } label: {
                            Text(drive.saved.contains(file.id) ? "另存" : "保存")
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityHint("将副本存到「文件」")
                        Button(role: .destructive) {
                            pendingRemoval = file
                        } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("丢弃临时文件")
                        .alert("丢弃临时文件？", isPresented: Binding(
                            get: { pendingRemoval?.id == file.id },
                            set: { if !$0 && pendingRemoval?.id == file.id { pendingRemoval = nil } }
                        )) {
                            Button("丢弃临时文件", role: .destructive) {
                                drive.saved.remove(file.id)
                                drive.received.removeAll { $0.id == file.id }
                            }
                            Button("取消", role: .cancel) {}
                        } message: {
                            Text(verbatim: file.name + (drive.saved.contains(file.id)
                                ? "\n已另存的副本会保留。" : "\n此文件尚未另存，丢弃后无法恢复。"))
                        }
                    }
                }
            } header: {
                Text("收到的临时文件")
            } footer: {
                Text("收到的临时文件仅保留在本页，不会对外共享。请在返回上一级前另存需要的文件。")
            }
        }
        .toolboxList()
        .navigationTitle("无线 U 盘")
        .loadedWorkspace(active: showsWorkspaceControls,
                         backTitle: downloads.isEmpty ? "返回选择文件" : "返回链接下载",
                         trashTitle: "清除本次传输", trashIdentifier: "drive-trash",
                         actionsDisabled: drive.importing,
                         back: { clearSession(downloads.isEmpty ? .reset : .leave) },
                         trash: { clearSession(.reset) })
        .toolbar {
            if !downloads.isEmpty && hasFiles && !showsWorkspaceControls {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { clearSession(.reset) } label: {
                        Image(systemName: "trash")
                    }
                    .tint(.red)
                    .accessibilityLabel("清除本次传输")
                    .accessibilityIdentifier("drive-trash")
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if drive.clearNotice != nil {
                ImportNotice(message: $drive.clearNotice)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.regularMaterial)
                    .onChange(of: drive.hasUnsavedFiles) { _, hasUnsaved in
                        if !hasUnsaved { drive.clearNotice = nil }
                    }
            }
        }
        .alert("清除本次传输？", isPresented: $confirmingClear, presenting: drive.pendingClear) { request in
            Button("清除本次传输", role: .destructive) {
                if drive.confirmClear(request) == .leave { dismiss() }
            }
            Button("取消", role: .cancel) { drive.cancelClear() }
        } message: { request in
            let session = drive.server == nil ? "" : "当前会话将停止。"
            let warning = request.unsavedCount == 0 ? "没有待另存的接收文件。" :
                "有 \(request.unsavedCount) 个接收文件尚未另存，清除后无法恢复。"
            Text(session + warning + "原件和已另存的副本会保留。")
        }
        .onAppear {
            #if DEBUG && targetEnvironment(simulator)
            FileImportSample.preparePasteIfRequested()
            #endif
            guard !loadedDownloads, !downloads.isEmpty else { return }
            loadedDownloads = true
            drive.add(downloads.map { .picked($0.file.url, format: .drive) })
        }
        .modifier(DocumentImport(route: $importing, format: .drive, multiple: true,
                                 issue: $drive.importIssue, receive: drive.add))
        .sheet(item: $exporting) { file in
            LocalExportPicker(url: file.url) { completed in
                if completed { drive.saved.insert(file.id) }
                exporting = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { drive.stop("应用进入后台，传输已停止。") }
        }
        .onDisappear {
            confirmingClear = false
            drive.cancelClear()
            drive.stop()
        }
    }

    @ViewBuilder private var selectionControls: some View {
        Button {
            drive.importIssue = nil
            importing = .files
        } label: {
            ResponsiveRow {
                Label("选择文件", systemImage: "plus.circle")
                Spacer(minLength: 0)
                Text("可多选").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("drive-import")
        if let route = importing {
            Text(route.isFolder ? "请选中目录，再勾选需要的文件。" :
                 "正在等待系统返回文件。若有「打开」按钮，请点它确认。未返回时可重选或粘贴原件。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        ImportAlternatives(format: .drive, route: $importing) { files in
            importing = nil
            drive.add(files)
        }
        .buttonStyle(.borderless)
    }

    private func row<Actions: View>(_ file: DriveFile, @ViewBuilder actions: () -> Actions) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: file.name).privacySensitive()
                    .fixedSize(horizontal: false, vertical: true)
                Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
                if drive.saved.contains(file.id) {
                    Label("已保存副本", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(Color.toolboxTint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8, content: actions)
        }
        .buttonStyle(.borderless)
    }
}
