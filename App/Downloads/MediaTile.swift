import SwiftUI
import ImageIO
import AVFoundation

struct MediaTile: View {
    let link: MediaLink
    let localFile: URL?
    let index: Int
    let selected: Bool
    let saved: Bool
    let single: Bool

    @State private var result: TileResult?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let request = TileRequest(link: link, file: localFile, single: single,
                                  mayFetchCover: localFile == nil && scenePhase == .active)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        // Keep the remote cover visible while a local video frame is decoded.
        let current = result?.request.link == request.link ? result : nil
        Color.toolboxWell
            .aspectRatio(single ? 16.0 / 9.0 : 1, contentMode: .fit)
            .overlay {
                if let image = current?.thumbnail {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFill()
                } else if current == nil {
                    ProgressView().controlSize(.small).tint(Color.toolboxTint)
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: link.kind == .image ? "photo" : "play.rectangle")
                            .font(.title3)
                        Text("暂无预览").font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 3)
                }
            }
            .overlay(alignment: .topTrailing) { checkmark.padding(7) }
            .overlay(alignment: .bottomLeading) { caption.padding(7) }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(selected ? Color.toolboxGlow : Color.primary.opacity(0.09),
                                   lineWidth: selected ? 2.5 : 0.5)
            }
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(link.kind == .image ? "图片" : "视频") \(index)\(saved ? "，已存" : "")")
            .accessibilityValue(selected ? "已选" : "未选")
            .task(id: request) {
                guard result?.request != request || result?.thumbnail == nil else { return }
                let image = try? await ThumbnailReader.shared.load(request)
                guard !Task.isCancelled else { return }
                result = TileResult(request: request, thumbnail: image ?? current?.thumbnail)
            }
    }

    private var checkmark: some View {
        Circle()
            .fill(selected ? Color.toolboxGlow : Color.black.opacity(0.22))
            .overlay {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.83))
                }
            }
            .overlay { Circle().strokeBorder(.white, lineWidth: 1.8) }
            .frame(width: 24, height: 24)
            .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
    }

    private var caption: some View {
        HStack(spacing: 4) {
            if link.kind != .image {
                Image(systemName: link.isAnimated ? "photo.on.rectangle.angled" : "video.fill")
            }
            Text(verbatim: String(index)).monospacedDigit()
            if saved {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.toolboxGlow)
                if single { Text("已存") }
            }
        }
        .font(.caption2.weight(.semibold)).lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(.black.opacity(0.54), in: Capsule())
    }
}

private struct TileRequest: Equatable, Sendable {
    let link: MediaLink
    let file: URL?
    let single: Bool
    let mayFetchCover: Bool
}

private struct TileResult {
    let request: TileRequest
    let thumbnail: CGImage?
}

// A grid inside a List can prepare many cells at once. Keep at most three in flight,
// and decode only the first still or a single video frame, away from the main actor.
private actor ThumbnailReader {
    static let shared = ThumbnailReader()
    private var available = 3
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var activeCovers: [String: Task<Data, Error>] = [:]
    private let cachedCovers: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    func load(_ request: TileRequest) async throws -> CGImage {
        try Task.checkCancellation()
        if available > 0 {
            available -= 1
        } else {
            await withCheckedContinuation { continuation in
                if request.single { waiting.insert(continuation, at: 0) }
                else { waiting.append(continuation) }
            }
        }
        defer {
            if waiting.isEmpty { available += 1 }
            else { waiting.removeFirst().resume() }
        }
        try Task.checkCancellation()
        let maxEdge = request.single ? 1024 : 384
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let source: CGImageSource?
        if let file = request.file, request.link.kind == .image {
            guard file.isFileURL else { throw LinkError.invalidFile }
            source = CGImageSourceCreateWithURL(file as CFURL, options)
        } else {
            if let file = request.file,
               !MediaFormat.requiresFileTransfer(file.pathExtension),
               file.pathExtension.lowercased() != "ts" {
                let frame = try? await MediaVideo.previewDownloadedMovie(file, maxEdge: maxEdge)
                try Task.checkCancellation()
                if let frame { return frame }
            }
            let bytes = try await cover(request)
            try Task.checkCancellation()
            source = CGImageSourceCreateWithData(bytes as CFData, options)
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge
        ]
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
        else { throw LinkError.invalidFile }
        return image
    }

    private func cover(_ request: TileRequest) async throws -> Data {
        guard let url = request.link.previewURL ?? (request.link.kind == .image ? request.link.url : nil) else {
            throw LinkError.invalidFile
        }
        let key = url.absoluteString + "\n" + (request.link.referer?.absoluteString ?? "")
        if let bytes = cachedCovers.object(forKey: key as NSString) { return bytes as Data }
        if let active = activeCovers[key] { return try await active.value }
        guard request.mayFetchCover else { throw LinkError.invalidFile }
        let transfer = Task { try await MediaResolver.previewData(request.link) }
        activeCovers[key] = transfer
        defer { activeCovers[key] = nil }
        let bytes = try await transfer.value
        cachedCovers.setObject(bytes as NSData, forKey: key as NSString, cost: bytes.count)
        return bytes
    }
}

extension MediaVideo {
    static func downloadedVideoAsset(_ file: URL) -> AVURLAsset {
        AVURLAsset(url: file, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
    }

    static func previewDownloadedMovie(_ file: URL, maxEdge: Int) async throws -> CGImage {
        guard file.isFileURL else { throw LinkError.invalidFile }
        let asset = downloadedVideoAsset(file)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw LinkError.invalidFile
        }
        let start = try await video.load(.timeRange).start
        guard start.isNumeric else { throw LinkError.invalidFile }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: CGFloat(maxEdge), height: CGFloat(maxEdge))
        let (image, _) = try await generator.image(at: start)
        try Task.checkCancellation()
        return image
    }
}

/// View the entire image (or a video poster) before choosing which originals to save.
/// Keep the same LinkSession and item IDs, including photos already saved.
struct DownloadPreview: View {
    @ObservedObject var session: LinkSession
    @State private var selection: Int
    @Environment(\.dismiss) private var dismiss

    init(session: LinkSession, initial: Int) {
        self.session = session
        _selection = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            if let index = session.items.firstIndex(where: { $0.id == selection }) {
                let current = session.items[index]
                let showsOrigin = session.showsOrigins
                VStack(spacing: 12) {
                    if showsOrigin {
                        Text(verbatim: current.link.origin.downloadSourceTitle)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .accessibilityIdentifier("link-preview-origin")
                    }
                    TabView(selection: $selection) {
                        ForEach(session.items) { item in
                            PosterPage(item: item, active: item.id == selection, showsOrigin: showsOrigin)
                                .tag(item.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    HStack(spacing: 10) {
                        if session.items.count > 1 {
                            step(-1, index: index)
                        }
                        Button { session.toggle(selection) } label: {
                            Label(current.selected ? "已选择" : "选择此项",
                                  systemImage: current.selected ? "checkmark.circle.fill" : "circle")
                                .font(.headline)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityValue(current.selected ? "已选" : "未选")
                        .accessibilityHint(current.selected ? "点按取消选择" : "点按选中")
                        .accessibilityIdentifier("link-preview-select")
                        if session.items.count > 1 {
                            step(1, index: index)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 12)
                }
                .background(ToolboxBackdrop())
                .navigationTitle("\(current.link.kind == .image ? "图片" : "视频封面") \(index + 1) / \(session.items.count)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }.accessibilityIdentifier("link-preview-done")
                    }
                }
            }
        }
        .tint(Color.toolboxTint)
        .presentationDragIndicator(.visible)
    }

    private func step(_ offset: Int, index: Int) -> some View {
        let next = index + offset
        return Button {
            if session.items.indices.contains(next) { selection = session.items[next].id }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.headline).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(offset < 0 ? "上一项" : "下一项")
        .accessibilityIdentifier(offset < 0 ? "link-preview-prev" : "link-preview-next")
        .disabled(!session.items.indices.contains(next))
    }
}

private struct PosterPage: View {
    private struct Load: Equatable {
        let active: Bool
        let retry: Int
        let request: TileRequest
    }

    let item: DownloadChoice
    let active: Bool
    let showsOrigin: Bool
    @State private var image: CGImage?
    @State private var failed = false
    @State private var retry = 0
    @Environment(\.scenePhase) private var scenePhase

    private var unavailablePosterMessage: String? {
        guard item.link.kind != .image, item.link.previewURL == nil else { return nil }
        if item.requiresFileTransfer { return "此视频可以存到“文件”或分享。" }
        if item.file == nil { return "链接没有提供封面。下载后可以查看系统能解码的视频画面。" }
        return nil
    }

    var body: some View {
        let request = TileRequest(link: item.link, file: item.file?.url, single: true,
                                  mayFetchCover: scenePhase == .active && (item.file == nil || retry > 0))
        ZStack {
            if let image {
                Image(image, scale: 1, label: Text(item.accessibilityTitle(includingOrigin: showsOrigin)))
                    .resizable().scaledToFit()
                    .accessibilityIdentifier("link-preview-image-\(item.id)")
            } else if let message = unavailablePosterMessage {
                ContentUnavailableView("暂无预览", systemImage: "film", description: Text(message))
            } else if failed {
                ContentUnavailableView {
                    Label("暂时无法预览", systemImage: "photo")
                } description: {
                    Text("可继续选择此项或查看其他内容。")
                } actions: {
                    Button("重试") { failed = false; retry += 1 }.buttonStyle(.bordered)
                }
            } else {
                ProgressView("正在载入预览…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Load(active: active, retry: retry, request: request)) {
            guard active else { image = nil; retry = 0; return }
            guard image == nil, unavailablePosterMessage == nil else { return }
            failed = false
            do {
                let poster = try await ThumbnailReader.shared.load(request)
                try Task.checkCancellation()
                image = poster
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .onDisappear { image = nil }
    }
}
