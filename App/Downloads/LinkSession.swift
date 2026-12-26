import SwiftUI
import Photos
import AVFoundation

extension MediaOrigin {
    var downloadSourceTitle: String {
        switch self {
        case .original: return "本帖附件"
        case .quoted(let author): return author.map { "引用帖附件 · @\($0)" } ?? "引用帖附件"
        case .reposted(let author): return author.map { "转发原帖附件 · @\($0)" } ?? "转发原帖附件"
        }
    }
}

struct DownloadChoice: Identifiable {
    let id: Int
    let link: MediaLink
    var selected: Bool
    var issue: String?
    var file: MediaFile?
    // Retain each batch until its files are no longer displayed or shared.
    var folder: MediaFolder?
    var saved = false
    var hasAudio: Bool?
    var canExportM4A: Bool?
    var nativeVideoAvailable: Bool?
    var gif: MediaFile?
    var gifFolder: MediaFolder?
    var gifSaved = false

    var isTS: Bool { file?.url.pathExtension.lowercased() == "ts" }
    var requiresFileTransfer: Bool {
        isTS || nativeVideoAvailable == false ||
            (file.map { MediaFormat.requiresFileTransfer($0.url.pathExtension) } ?? link.fileOnly)
    }
    var title: String {
        if link.isAnimated { return link.url.host == "files.mastodon.social" ? "动图 \(id)" : "X 动图 \(id)" }
        if link.kind == .hls { return "M3U8 点播 \(id)" }
        return link.kind == .image ? "图片 \(id)" : "视频 \(id)"
    }

    func accessibilityTitle(includingOrigin: Bool) -> String {
        includingOrigin ? "\(title)，\(link.origin.downloadSourceTitle)" : title
    }
}

struct LinkExport: Identifiable {
    let id = UUID()
    let files: [DownloadedFile]
    var urls: [URL] { files.map(\.file.url) }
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
    private var shareVideoCheck: Task<Void, Never>?

    var busy: Bool { !status.isEmpty }
    var selectedCount: Int { items.filter(\.selected).count }
    var showsOrigins: Bool { items.contains { $0.link.origin != .original } }
    var eligibleCount: Int { items.filter { $0.selected && !$0.saved && !$0.requiresFileTransfer }.count }
    var mustShareSelection: Bool {
        let selection = items.filter(\.selected)
        let relevant = selection.isEmpty ? items : selection
        return !relevant.isEmpty && relevant.allSatisfy(\.requiresFileTransfer)
    }
    var savedCount: Int { items.filter(\.saved).count + items.filter(\.gifSaved).count }
    var actions: [DownloadAction] {
        let selection = items.filter(\.selected)
        return DownloadAction.choices(for: selection.map(\.link), hasTransportStream: selection.contains(where: \.isTS))
            .filter { action in
                switch action {
                case .drive: return DriveView.canTransfer
                case .audio:
                    return selection.first?.canExportM4A != false && selection.first?.hasAudio != false
                        && !selection.contains(where: \.requiresFileTransfer)
                case .transcribe:
                    return selection.first?.hasAudio != false && !selection.contains(where: \.requiresFileTransfer)
                default: return !selection.contains(where: \.requiresFileTransfer)
                }
            }
    }
    var hasTemporaryFiles: Bool {
        items.contains { ($0.file != nil && !$0.saved) || ($0.gif != nil && !$0.gifSaved) }
    }

    func clear() {
        guard !busy else { return }
        shareVideoCheck?.cancel()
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
            let links = try await MediaResolver.resolve(text, includeQuote: true)
            try Task.checkCancellation()
            guard !links.isEmpty else { throw MediaFailure("未找到可下载的公开图片或视频。") }
            shareVideoCheck?.cancel()
            source = text
            batch = UUID()
            items = links.enumerated().map { index, link in
                DownloadChoice(id: index + 1, link: link, selected: links.count == 1 && !link.origin.isQuote)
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

    private func verifyNativeVideo(_ file: MediaFile, at index: Int) async throws {
        guard items.indices.contains(index), items[index].file?.url == file.url,
              items[index].link.kind != .image, !items[index].requiresFileTransfer,
              items[index].nativeVideoAvailable == nil else { return }
        let available: Bool
        do {
            _ = try await MediaVideo.previewDownloadedMovie(file.url, maxEdge: 64)
            available = true
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            available = false
        }
        try Task.checkCancellation()
        guard items.indices.contains(index), items[index].file?.url == file.url,
              items[index].nativeVideoAvailable == nil else { return }
        items[index].nativeVideoAvailable = available
    }

    private func checkSharedVideos() {
        let candidates = items.enumerated().compactMap { index, item -> (Int, DownloadedFile)? in
            guard item.link.kind != .image, !item.requiresFileTransfer, item.nativeVideoAvailable == nil,
                  let file = item.file, let folder = item.folder else { return nil }
            return (index, DownloadedFile(file: file, folder: folder))
        }
        guard !candidates.isEmpty else { return }
        shareVideoCheck?.cancel()
        // The system share sheet only needs the original files. Check decoding separately.
        shareVideoCheck = Task(priority: .utility) { [weak self] in
            for (index, download) in candidates {
                guard !Task.isCancelled else { return }
                try? await self?.verifyNativeVideo(download.file, at: index)
            }
        }
    }

    func processSelection(saveToPhotos: Bool) {
        guard !saveToPhotos || PhotoExport.hasAddPurpose else {
            message = PhotoExport.unavailableMessage
            return
        }
        let chosen = items.indices.filter { index in
            let item = items[index]
            return item.selected && (!saveToPhotos || (!item.saved && !item.requiresFileTransfer))
        }
        guard !chosen.isEmpty else { return }
        begin(saveToPhotos ? "正在检查相册权限…" : "正在准备分享…") { [self] in
            if saveToPhotos { try await PhotoExport.requestAccess() }
            var ready = [DownloadedFile]()
            var saved = 0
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
                        status = "正在检查文件格式 · " + count
                        try await verifyNativeVideo(file, at: index)
                        guard !items[index].requiresFileTransfer else {
                            throw MediaFailure("系统无法保存此格式到相册，请点分享按钮存到“文件”。")
                        }
                        status = "正在保存到相册 · " + count
                        lastPhoto = offset == chosen.count - 1
                        committingPhoto = true
                        defer { committingPhoto = false }
                        try await PhotoExport.save([file], as: items[index].link.kind == .image ? .photo : .video)
                        items[index].saved = true
                        saved += 1
                    } else {
                        guard let folder = items[index].folder else { throw LinkError.storage }
                        ready.append(DownloadedFile(file: file, folder: folder))
                    }
                } catch {
                    try Task.checkCancellation()
                    failures += 1
                    items[index].issue = error.localizedDescription
                }
            }
            try Task.checkCancellation()
            if !ready.isEmpty {
                export = LinkExport(files: ready)
                checkSharedVideos()
            }
            guard failures > 0 else { return }
            if saveToPhotos {
                message = saved == 0 ? "没有项目存入相册。请查看各项原因。"
                    : "已保存 \(saved) 项到相册，\(failures) 项未保存。"
            } else {
                message = ready.isEmpty ? "没有文件可分享。请查看各项原因后重试。"
                    : "有 \(failures) 项未能下载。本次分享仅包含已下载的 \(ready.count) 项。"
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
                    throw MediaFailure(DriveView.canTransfer
                                       ? "已合并为 TS，请先存到“文件”并转换成 MP4，或发送到无线 U 盘。"
                                       : "已合并为 TS，请先存到“文件”并转换成 MP4。")
                }
                if action != .drive {
                    status = "正在检查文件格式 · \(offset + 1) / \(chosen.count)"
                    try await verifyNativeVideo(file, at: index)
                    guard !items[index].requiresFileTransfer else {
                        throw MediaFailure("系统无法解码此视频。已保留原文件，可从下载页存入“文件”或分享。")
                    }
                }
                switch action {
                case .audio, .transcribe:
                    let asset = MediaVideo.downloadedVideoAsset(file.url)
                    let hasAudio: Bool
                    do {
                        let tracks = try await asset.loadTracks(withMediaType: .audio)
                        hasAudio = !tracks.isEmpty
                    } catch {
                        try Task.checkCancellation()
                        throw MediaFailure("无法读取视频的音轨。已保留原文件，可分享或存到“文件”。")
                    }
                    try Task.checkCancellation()
                    items[index].hasAudio = hasAudio
                    guard hasAudio else { throw MediaFailure("所选视频没有音轨。仍可提取画面字幕或转为 GIF。") }
                    if action == .audio {
                        let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A)
                        let canExport = exporter?.supportedFileTypes.contains(.m4a) == true
                        items[index].canExportM4A = canExport
                        guard canExport else { throw MediaFailure("此音轨不支持导出为 M4A。仍可转写语音或分享原文件。") }
                    }
                default:
                    break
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
        guard let index = items.firstIndex(where: {
            $0.id == id && $0.link.isAnimated && $0.gif == nil && !$0.requiresFileTransfer
        }) else { return }
        begin("正在下载动图…") { [self] in
            let source = try await fetch(index)
            try Task.checkCancellation()
            status = "正在检查动图格式…"
            try await verifyNativeVideo(source, at: index)
            guard !items[index].requiresFileTransfer else {
                throw MediaFailure("系统无法将此视频转为 GIF，已保留原文件用于分享。")
            }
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
        guard PhotoExport.hasAddPurpose else {
            message = PhotoExport.unavailableMessage
            return
        }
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
                if Task.isCancelled {
                    message = hasTemporaryFiles ? "已取消。已完成的临时文件仍保留在本页。" : "已取消。"
                } else {
                    message = error.localizedDescription
                }
            }
        }
    }

    func cancel() {
        guard let work, !isCancelling, !(committingPhoto && lastPhoto) else { return }
        isCancelling = true
        work.cancel()
    }

    deinit { shareVideoCheck?.cancel() }
}
