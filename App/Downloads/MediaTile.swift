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
                    if link.kind != .image {
                        Image(systemName: "play.fill")
                            .font(single ? .title3 : .footnote)
                            .foregroundStyle(.white)
                            .padding(single ? 14 : 9)
                            .background(.black.opacity(0.40), in: Circle())
                    }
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
            await withCheckedContinuation { waiting.append($0) }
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
