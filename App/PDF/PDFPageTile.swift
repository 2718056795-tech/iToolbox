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
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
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
                                Image(systemName: "doc.badge.ellipsis").font(.title3)
                                Text("暂无预览").font(.caption2)
                            }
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
                        .fill(selected ? Color.toolboxGlow : Color.black.opacity(0.24))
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
        .task(id: leaf) {
            guard result?.leaf != leaf else { return }
            let image = try? await PDFPageRenderer.thumbnails.render(leaf)
            guard !Task.isCancelled else { return }
            result = Thumbnail(leaf: leaf, image: image)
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
                  let page = document.page(at: leaf.index)?.pageRef else {
                throw MediaFailure("无法读取此页，请检查原始 PDF。")
            }
            try Task.checkCancellation()
            guard let image = raster.render(page, rotation: leaf.rotation) else {
                throw MediaFailure("无法生成预览，请检查页面尺寸或可用内存。")
            }
            try Task.checkCancellation()
            return image
        }
    }
}
