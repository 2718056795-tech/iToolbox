import SwiftUI
import ImageIO

struct CutoutOptions: View {
    @Binding var background: SubjectBackground
    let input: MediaFile?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: [GridItem] {
        let count = typeSize >= .accessibility4 ? 1 : typeSize >= .xxLarge ? 2 : 4
        return Array(repeating: GridItem(.flexible(minimum: 44), spacing: 8), count: count)
    }

    var body: some View {
        Section {
            Panel {
                HStack(spacing: 12) {
                    if let input { CutoutThumbnail(url: input.url) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("背景").font(.headline)
                        Text("PNG · 长边最多 4096 像素，最多 1200 万像素")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(SubjectBackground.allCases, id: \.self) { option in
                        swatch(option)
                    }
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private func swatch(_ option: SubjectBackground) -> some View {
        let selected = option == background
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button { background = option } label: {
            VStack(spacing: 4) {
                Group {
                    switch option {
                    case .clear: TransparencyGrid()
                    case .white: Color.white
                    case .blue: Color(red: 0, green: 0, blue: 1)
                    case .red: Color(red: 1, green: 0, blue: 0)
                    }
                }
                .frame(width: 28, height: 28).clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.16)))
                .overlay {
                    if selected {
                        Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                            .foregroundStyle(option == .blue || option == .red ? Color.white : Color.black)
                    }
                }
                .accessibilityHidden(true)
                Text(option.rawValue).font(.subheadline.weight(selected ? .semibold : .regular))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? Color.toolboxTint.opacity(0.08) : Color.toolboxWell, in: shape)
            .overlay { if selected { shape.strokeBorder(Color.toolboxTint, lineWidth: 2) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("cutout-background-" + option.rawValue)
    }
}

struct CutoutIssues: View {
    let title: String
    let items: [String]

    var body: some View {
        Section {
            if items.count == 1, let message = items.first {
                row(message)
            } else {
                DisclosureGroup("\(title) · \(items.count) 张") {
                    ForEach(items, id: \.self) { row($0) }
                }
                .tint(Color.toolboxTint)
            }
        }
    }

    private func row(_ message: String) -> some View {
        Label {
            Text(verbatim: message).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true).privacySensitive()
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .accessibilityIdentifier("cutout-error")
    }
}

struct CutoutThumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        TransparencyGrid()
            .frame(width: 72, height: 72)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit().privacySensitive()
                } else {
                    Image(systemName: "photo").foregroundStyle(.black.opacity(0.6))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
            .task(id: url) {
                image = nil
                let preview = await CutoutPreviews.shared.thumbnail(url)
                if !Task.isCancelled { image = preview }
            }
            .onDisappear { image = nil }
    }
}

private struct TransparencyGrid: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let side: CGFloat = 8
            for row in 0..<Int(ceil(size.height / side)) {
                for column in 0..<Int(ceil(size.width / side)) where (row + column).isMultiple(of: 2) {
                    let tile = CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side)
                    context.fill(Path(tile), with: .color(.black.opacity(0.12)))
                }
            }
        }
    }
}

// Only small, visible bitmaps leave the serial image decoder.
private actor CutoutPreviews {
    static let shared = CutoutPreviews()

    func thumbnail(_ file: URL) -> CGImage? {
        autoreleasepool {
            guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  CGImageSourceGetCount(source) > 0 else { return nil }
            let index = CGImageSourceGetPrimaryImageIndex(source)
            guard let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                  (try? SubjectCutout.thumbnailEdge(width: width, height: height)) != nil else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 216,
                kCGImageSourceShouldCacheImmediately: true
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        }
    }
}
