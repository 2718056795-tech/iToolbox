import SwiftUI
import UIKit

@MainActor
private final class DriveModel: ObservableObject {
    @Published var sending: [DriveFile] = []
    @Published var received: [DriveFile] = []
    @Published var message: String?
    @Published private(set) var server: DriveServer?
    @Published private(set) var address: String?
    @Published private(set) var importing = false
    private var generation = UUID()
    private var selection: Task<[DriveFile], Error>?

    func add(_ items: [ImportItem]) {
        guard server == nil, !importing, !items.isEmpty else { return }
        guard sending.count + items.count <= DriveRequest.countLimit else {
            message = DriveFileError.limit.localizedDescription
            return
        }
        importing = true
        message = nil
        let previous = sending.reduce(0) { $0 + $1.size }
        let task = Task.detached(priority: .userInitiated) {
            var bytes = previous
            var files = [DriveFile]()
            for item in items {
                try Task.checkCancellation()
                let file = try await DriveFile.selected(item)
                bytes += file.size
                guard bytes <= DriveRequest.totalLimit else { throw DriveFileError.limit }
                files.append(file)
            }
            return files
        }
        selection = task
        Task { [weak self] in
            let result = await task.result
            guard let self else { return }
            self.importing = false
            self.selection = nil
            switch result {
            case .success(let files): self.sending.append(contentsOf: files)
            case .failure(let error): self.message = error.localizedDescription
            }
        }
    }

    func start() {
        guard server == nil, !importing else { return }
        let key = UUID()
        generation = key
        message = nil
        let service = DriveServer(files: sending) { [weak self] event in
            DispatchQueue.main.async {
                guard let self, self.generation == key else { return }
                switch event {
                case .listening(let address): self.address = address
                case .received(let file, let confirm):
                    self.received.insert(file, at: 0)
                    confirm()
                case .ended(let reason): self.stop(reason)
                }
            }
        }
        server = service
        service.start()
    }

    func stop(_ reason: String? = nil) {
        guard let server else { return }
        generation = UUID()
        server.stop()
        self.server = nil
        address = nil
        message = reason
    }

    deinit {
        selection?.cancel()
    }
}

struct DriveView: View {
    var downloads: [DownloadedFile] = []
    @State private var loadedDownloads = false
    @StateObject private var drive = DriveModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing: ImportRoute?
    @State private var exporting: DriveFile?

    var body: some View {
        List {
            Section {
                if let server = drive.server {
                    if let address = drive.address {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("在同一 Wi-Fi 的浏览器打开", systemImage: "wifi")
                            Text(verbatim: address).font(.headline.monospaced()).textSelection(.enabled)
                            Text("访问码").font(.subheadline).foregroundStyle(.secondary)
                            Text(verbatim: server.pin).font(.title.bold().monospacedDigit()).foregroundStyle(.tint)
                            HStack {
                                Text("自动停止倒计时")
                                Text(server.deadline, style: .timer).monospacedDigit()
                            }
                            .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        ProgressView("正在打开临时会话…")
                    }
                    Button(role: .destructive) { drive.stop("会话已停止。") } label: {
                        Label("停止传输", systemImage: "stop.circle.fill")
                    }
                } else {
                    Button { drive.start() } label: {
                        Label("开启临时会话", systemImage: "personalhotspot")
                    }
                    .disabled(drive.importing)
                }
                if let message = drive.message {
                    Text(message).font(.subheadline).foregroundStyle(.secondary)
                }
            } footer: {
                Text("仅在可信的 Wi-Fi 下使用。HTTP 没有加密，知道访问码的同网段设备可下载所选文件和上传文件。10 分钟后、离开此页或进入后台时停止传输。")
            }

            Section {
                ForEach(drive.sending) { file in
                    row(file) {
                        Button(role: .destructive) {
                            drive.sending.removeAll { $0.id == file.id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .accessibilityLabel("取消共享")
                        .disabled(drive.server != nil || drive.importing)
                    }
                }
                if drive.importing {
                    ProgressView("正在准备文件…")
                } else if drive.server == nil {
                    Button { importing = .files } label: {
                        Label("选择文件", systemImage: "plus.circle")
                    }
                    Button { importing = .folder } label: {
                        Label("从文件夹选择", systemImage: "folder")
                    }
                    .accessibilityIdentifier("import-folder")
                } else if drive.sending.isEmpty {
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
                        Button("保存") { exporting = file }
                        Button(role: .destructive) {
                            drive.received.removeAll { $0.id == file.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("丢弃临时文件")
                    }
                }
            } header: {
                Text("收到的临时文件")
            } footer: {
                Text("收到的文件不会对外共享。切换标签或进入后台会停止共享，临时副本仍在本页。返回上一级前请保存需要的文件。")
            }
        }
        .toolboxList()
        .navigationTitle("无线 U 盘")
        .onAppear {
            guard !loadedDownloads, !downloads.isEmpty else { return }
            loadedDownloads = true
            drive.add(downloads.map { .picked($0.file.url, format: .drive) })
        }
        .modifier(DocumentImport(route: $importing, format: .drive, multiple: true,
                                 issue: $drive.message, receive: drive.add))
        .sheet(item: $exporting) { file in
            DriveExport(file: file)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { drive.stop("应用进入后台，传输已停止。") }
        }
        .onDisappear { drive.stop() }
    }

    private func row<Actions: View>(_ file: DriveFile, @ViewBuilder actions: () -> Actions) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: file.name)
                Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            actions()
        }
        .buttonStyle(.borderless)
    }
}

private struct DriveExport: UIViewControllerRepresentable {
    let file: DriveFile

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
