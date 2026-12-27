import SwiftUI
import PDFKit

struct PDFPageTile: View {
    let leaf: PDFLeaf
    let number: Int
    let selected: Bool

    @State private var result: Thumbnail?

    private struct Thumbnail {
        let leaf: PDFLeaf
        let image: CGImage?
        let covered: Bool
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let covered = result?.leaf == leaf && result?.covered == true
        let hiddenReason = tr("含批注或表单，已隐藏预览", "Preview hidden for annotations or forms")
        VStack(spacing: 7) {
            Color.toolboxWell
                .aspectRatio(0.79, contentMode: .fit)
                .overlay {
                    if let result, result.leaf == leaf {
                        if let image = result.image {
                            Image(decorative: image, scale: 1)
                                .resizable().scaledToFit().padding(9)
                                .shadow(color: .black.opacity(0.17), radius: 3, y: 1)
                                .privacySensitive()
                        } else {
                            VStack(spacing: 5) {
                                Image(systemName: covered ? "lock.fill" : "doc.badge.ellipsis").font(.title3)
                                Text(covered ? hiddenReason : tr("暂无预览", "No preview"))
                                    .font(.caption2).multilineTextAlignment(.center)
                            }
                            .padding(.horizontal, 8)
                            .foregroundStyle(.secondary)
                        }
                    } else {
                        ProgressView().controlSize(.small).tint(Color.toolboxTint)
                    }
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(selected ? Color.toolboxTint : Color.primary.opacity(0.09),
                                       lineWidth: selected ? 2 : 0.5)
                }
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(selected ? Color.toolboxAction : Color.black.opacity(0.24))
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Color.white)
                            }
                        }
                        .overlay { Circle().strokeBorder(.white, lineWidth: 1.8) }
                        .frame(width: 24, height: 24)
                        .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
                        .padding(7)
                }
            HStack(spacing: 5) {
                Text(verbatim: String(number))
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(Color.toolboxTint)
                    .fixedSize()
                Text(verbatim: leaf.name)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).privacySensitive()
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(number) 页，原文档第 \(leaf.index + 1) 页")
        .accessibilityValue(selected ? "已选" : "未选")
        .accessibilityHint(covered ? hiddenReason : "")
        .task(id: leaf) {
            guard result?.leaf != leaf else { return }
            let thumbnail: Thumbnail
            do {
                let image = try await PDFPageRenderer.thumbnails.render(leaf)
                thumbnail = Thumbnail(leaf: leaf, image: image, covered: false)
            } catch is CancellationError {
                return
            } catch PDFProcessor.Failure.covered {
                thumbnail = Thumbnail(leaf: leaf, image: nil, covered: true)
            } catch {
                thumbnail = Thumbnail(leaf: leaf, image: nil, covered: false)
            }
            guard !Task.isCancelled else { return }
            result = thumbnail
        }
        .onDisappear { result = nil }
    }
}

// Independent serial queues keep a full-page preview responsive during grid scrolling.
// Only inert bitmaps leave the renderer. PDF links and actions are never interactive.
actor PDFPageRenderer {
    static let thumbnails = PDFPageRenderer(.thumbnail)
    static let preview = PDFPageRenderer(.preview)
    private let raster: PDFRaster

    private init(_ raster: PDFRaster) { self.raster = raster }

    func render(_ leaf: PDFLeaf) throws -> CGImage {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard leaf.file.isFileURL, let document = PDFDocument(url: leaf.file) else {
                throw MediaFailure("无法读取本机文件，请重新添加 PDF。")
            }
            guard !document.isLocked else {
                throw MediaFailure("文档已锁定，请先解锁再添加。")
            }
            guard leaf.index >= 0, leaf.index < document.pageCount,
                  let page = document.page(at: leaf.index) else {
                throw MediaFailure("无法读取此页，请检查原始 PDF。")
            }
            try Task.checkCancellation()
            // Quartz omits annotations. The bitmap could reveal the content
            // under a mask even when the original looks fully covered.
            guard try PDFTextVisibility.isUncovered(page) else {
                throw PDFProcessor.Failure.covered(leaf.index + 1)
            }
            try Task.checkCancellation()
            guard let ref = page.pageRef, let image = raster.render(ref, rotation: leaf.rotation) else {
                throw MediaFailure("无法生成预览，请检查页面尺寸或可用内存。")
            }
            try Task.checkCancellation()
            return image
        }
    }
}
