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
    @Published private(set) var transferProgress: Progress?
    @Published var export: LinkExport?
    private var work: Task<Void, Never>?

    var busy: Bool { !status.isEmpty }
    var selectedCount: Int { items.filter(\.selected).count }
    var eligibleCount: Int { items.filter { $0.selected && !$0.saved && !$0.isTS }.count }
    var savedCount: Int { items.filter(\.saved).count + items.filter(\.gifSaved).count }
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

    private func photoPermission() async throws {
        guard PermissionPurpose.has("NSPhotoLibraryAddUsageDescription", or: "NSPhotoLibraryUsageDescription") else {
            throw MediaFailure("当前应用或容器缺少相册权限说明，请点分享按钮存储到“文件”。")
        }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            throw MediaFailure("未获相册添加权限。可在系统设置中允许，或点分享按钮存储到“文件”。")
        }
        try Task.checkCancellation()
    }

    private func save(_ file: MediaFile, as type: PHAssetResourceType) async throws {
        try Task.checkCancellation()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: type, fileURL: file.url, options: nil)
            }
        } catch {
            throw MediaFailure("未能存入相册。\(error.localizedDescription) 也可点分享按钮存到“文件”。")
        }
    }

    func processSelection(saveToPhotos: Bool) {
        let chosen = items.indices.filter { index in
            let item = items[index]
            return item.selected && (!saveToPhotos || (!item.saved && !item.isTS))
        }
        guard !chosen.isEmpty else { return }
        begin(saveToPhotos ? "正在检查相册权限…" : "正在准备分享…") { [self] in
            if saveToPhotos { try await photoPermission() }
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
                        try await save(file, as: items[index].link.kind == .image ? .photo : .video)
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
            try await photoPermission()
            try await save(file, as: .photo)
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

    func cancel() { work?.cancel() }
}
