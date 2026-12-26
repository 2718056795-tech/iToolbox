import SwiftUI
import Photos

struct DownloadChoice: Identifiable {
    let id: Int
    let link: MediaLink
    var selected: Bool
    var issue: String?
    var file: MediaFile?
    // Retain each batch until its files are no longer displayed or shared.
    var folder: MediaFolder?
    var saved = false
    var gif: MediaFile?
    var gifFolder: MediaFolder?
    var gifSaved = false

    var isTS: Bool { file?.url.pathExtension.lowercased() == "ts" }
    var title: String {
        if link.isAnimated { return "X 动图 \(id)" }
        if link.kind == .hls { return "M3U8 点播 \(id)" }
        return link.kind == .image ? "图片 \(id)" : "视频 \(id)"
    }
}

struct LinkExport: Identifiable {
    let id = UUID()
    let urls: [URL]
}

@MainActor
final class LinkSession: ObservableObject {
    @Published private(set) var items: [DownloadChoice] = []
    private(set) var batch = UUID()
    @Published private(set) var source = ""
    @Published private(set) var message: String?
    @Published private(set) var status = ""
    @Published private(set) var isCancelling = false
    @Published private(set) var committingPhoto = false
    private(set) var lastPhoto = false
    @Published private(set) var transferProgress: Progress?
    @Published var export: LinkExport?
    @Published var destination: DownloadDestination?
    private var work: Task<Void, Never>?

    var busy: Bool { !status.isEmpty }
    var selectedCount: Int { items.filter(\.selected).count }
    var eligibleCount: Int { items.filter { $0.selected && !$0.saved && !$0.isTS }.count }
    var savedCount: Int { items.filter(\.saved).count + items.filter(\.gifSaved).count }
    var actions: [DownloadAction] {
        let selection = items.filter(\.selected)
        return DownloadAction.choices(for: selection.map(\.link), hasTransportStream: selection.contains(where: \.isTS))
    }
    var hasTemporaryFiles: Bool {
        items.contains { ($0.file != nil && !$0.saved) || ($0.gif != nil && !$0.gifSaved) }
    }

    func clear() {
        guard !busy else { return }
        items = []
        source = ""
        message = nil
    }

    func toggle(_ id: Int) {
        guard !busy, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].selected.toggle()
        message = nil
    }

    func selectAll() {
        guard !busy else { return }
        let select = selectedCount < items.count
        for index in items.indices { items[index].selected = select }
        message = nil
    }

    func restoreSource() -> String {
        message = nil
        return source
    }

    func resolve(_ text: String) {
        begin("正在解析链接…") { [self] in
            let links = try await MediaResolver.resolve(text)
            try Task.checkCancellation()
            guard !links.isEmpty else { throw MediaFailure("未找到可下载的公开图片或视频。") }
            source = text
            batch = UUID()
            items = links.enumerated().map { index, link in
                DownloadChoice(id: index + 1, link: link, selected: links.count == 1)
            }
        }
    }

    // Export only full files. Previously downloaded items and successful saves are reused on retry.
    private func fetch(_ index: Int) async throws -> MediaFile {
        try Task.checkCancellation()
        if let file = items[index].file { return file }
        let folder = try MediaFolder()
        let progress = Progress(totalUnitCount: -1)
        if items[index].link.kind != .hls { progress.kind = .file }
        transferProgress = progress
        defer { transferProgress = nil }
        let url = try await MediaResolver.download(items[index].link, to: folder.url, index: items[index].id, progress: progress)
        let file = try MediaFile(url)
        items[index].file = file
        items[index].folder = folder
        return file
    }

    func processSelection(saveToPhotos: Bool) {
        let chosen = items.indices.filter { index in
            let item = items[index]
            return item.selected && (!saveToPhotos || (!item.saved && !item.isTS))
        }
        guard !chosen.isEmpty else { return }
        begin(saveToPhotos ? "正在检查相册权限…" : "正在准备分享…") { [self] in
            if saveToPhotos { try await PhotoExport.requestAccess() }
            var ready = [URL]()
            var failures = 0
            for (offset, index) in chosen.enumerated() {
                try Task.checkCancellation()
                let count = "\(offset + 1) / \(chosen.count)"
                status = "正在下载 · " + count
                items[index].issue = nil
                do {
                    let file = try await fetch(index)
                    try Task.checkCancellation()
                    if saveToPhotos {
                        guard !items[index].isTS else {
                            throw MediaFailure("已合并为 TS，请点分享按钮存到“文件”。")
                        }
                        status = "正在保存到相册 · " + count
                        lastPhoto = offset == chosen.count - 1
                        committingPhoto = true
                        defer { committingPhoto = false }
                        try await PhotoExport.save([file], as: items[index].link.kind == .image ? .photo : .video)
                        items[index].saved = true
                    } else {
                        ready.append(file.url)
                    }
                } catch {
                    try Task.checkCancellation()
                    failures += 1
                    items[index].issue = error.localizedDescription
                }
            }
            try Task.checkCancellation()
            if !ready.isEmpty { export = LinkExport(urls: ready) }
            if failures > 0 {
                message = "有 \(failures) 项未完成。已保留成功的文件。"
            }
        }
    }

    func open(_ action: DownloadAction) {
        guard actions.contains(action) else { return }
        let chosen = items.indices.filter { items[$0].selected }
        begin("正在准备文件…") { [self] in
            var next = [DownloadedFile]()
            var total: Int64 = 0
            for (offset, index) in chosen.enumerated() {
                try Task.checkCancellation()
                status = "正在准备 · \(offset + 1) / \(chosen.count)"
                items[index].issue = nil
                let file: MediaFile
                do { file = try await fetch(index) }
                catch {
                    try Task.checkCancellation()
                    items[index].issue = error.localizedDescription
                    throw MediaFailure("部分文件未下载。可取消勾选失败项，或直接重试。")
                }
                if action != .drive && items[index].isTS {
                    throw MediaFailure("已合并为 TS，请先存到“文件”并转换成 MP4，或发送到无线 U 盘。")
                }
                if action == .drive {
                    total += file.bytes
                    guard file.bytes <= Int64(DriveRequest.fileLimit) else {
                        throw MediaFailure("\(items[index].title) 超过无线 U 盘的单个文件上限 64 MiB。")
                    }
                    guard total <= Int64(DriveRequest.totalLimit) else { throw DriveFileError.limit }
                }
                guard let folder = items[index].folder else { throw LinkError.storage }
                next.append(DownloadedFile(file: file, folder: folder))
            }
            try Task.checkCancellation()
            destination = DownloadDestination(action: action, files: next)
        }
    }

    func makeGIF(_ id: Int) {
        guard let index = items.firstIndex(where: { $0.id == id && $0.link.isAnimated && $0.gif == nil }) else { return }
        begin("正在下载动图…") { [self] in
            let source = try await fetch(index)
            try Task.checkCancellation()
            let folder = try MediaFolder()
            let url = folder.url.appendingPathComponent("动图-\(id).gif")
            status = "正在生成 GIF…"
            let progress = Progress(totalUnitCount: -1)
            transferProgress = progress
            try await MediaVideo.gif(source.url, to: url, progress: progress)
            try Task.checkCancellation()
            items[index].gif = try MediaFile(url)
            items[index].gifFolder = folder
        }
    }

    func saveGIF(_ id: Int) {
        guard let index = items.firstIndex(where: { $0.id == id && !$0.gifSaved }),
              let file = items[index].gif else { return }
        begin("正在保存 GIF…") { [self] in
            try await PhotoExport.requestAccess()
            lastPhoto = true
            committingPhoto = true
            defer { committingPhoto = false }
            try await PhotoExport.save([file], as: .photo)
            items[index].gifSaved = true
        }
    }

    private func begin(_ label: String, operation: @MainActor @escaping () async throws -> Void) {
        guard !busy else { return }
        status = label
        message = nil
        work = Task {
            defer {
                transferProgress = nil
                isCancelling = false
                status = ""
                work = nil
            }
            do {
                try Task.checkCancellation()
                try await operation()
            } catch {
                message = Task.isCancelled ? "已取消，已完成的文件仍然保留。" : error.localizedDescription
            }
        }
    }

    func cancel() {
        guard let work, !isCancelling, !(committingPhoto && lastPhoto) else { return }
        isCancelling = true
        work.cancel()
    }
}
