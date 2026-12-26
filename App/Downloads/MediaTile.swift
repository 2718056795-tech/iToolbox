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

    var body: some View {
        let request = TileRequest(link: link, file: localFile, single: single)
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
        if let file = request.file {
            guard file.isFileURL else { throw LinkError.invalidFile }
            if request.link.kind != .image {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: CGFloat(maxEdge), height: CGFloat(maxEdge))
                let (image, _) = try await generator.image(at: .zero)
                return image
            }
            source = CGImageSourceCreateWithURL(file as CFURL, options)
        } else {
            let bytes = try await MediaResolver.previewData(request.link)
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
                VStack(spacing: 12) {
                    TabView(selection: $selection) {
                        ForEach(session.items) { item in
                            PosterPage(item: item, active: item.id == selection)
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
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 32)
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
    let item: DownloadChoice
    let active: Bool
    @State private var image: CGImage?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ZStack {
            if let image {
                Image(image, scale: 1, label: Text(item.title))
                    .resizable().scaledToFit()
                    .accessibilityIdentifier("link-preview-image-\(item.id)")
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
        .task(id: active ? retry : -1) {
            guard active else { image = nil; return }
            guard image == nil else { return }
            failed = false
            let request = TileRequest(link: item.link, file: item.file?.url, single: true)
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
