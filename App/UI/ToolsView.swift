import SwiftUI

struct FileToolsView: View {
    var body: some View {
        ToolGroup(DriveView.canTransfer ? "下载与传输" : "下载", .download,
                  DriveView.canTransfer ? .drive : nil, featured: true)
        ToolGroup("文档处理", .pdf, .notes)
        ToolGroup("文档转换", .toPDF, .fromPDF)
        ToolGroup("文字与表格", .imageText, .table)
        ToolGroup("本机处理", .documents, .copies)
    }
}

struct ToolsView: View {
    private var availableRadios: [Tool] {
        var tools: [Tool] = []
        if BluetoothView.canScan { tools.append(.bluetooth) }
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        if NFCView.canRead { tools.append(.nfc) }
        #endif
        return tools
    }

    var body: some View {
        ToolGroup("媒体处理", .compression, .conversion, featured: true)
        let radios = availableRadios
        if let first = radios.first {
            ToolGroup("附近设备", first, radios.dropFirst().first)
        }
        ToolGroup("专业工具", .cad, .optics)
    }
}

private enum Tool {
    case documents, copies
    case download, drive, pdf, notes, imageText, table, toPDF, fromPDF, compression, conversion, bluetooth, cad, optics
    #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
    case nfc
    #endif

    var info: (name: String, detail: String, symbol: String, tint: Color) {
        switch self {
        case .documents: return ("文档工坊", "扫描、签名、证件排版和工作流", "doc.viewfinder", .toolboxTint)
        case .copies: return ("本地副本", "处理记录、重命名与再次导出", "folder.fill", .blue)
        case .download: return ("链接下载", "公开视频、图集与 M3U8 点播", "arrow.down.circle.fill", .toolboxTint)
        case .drive: return ("无线 U 盘", "同一 Wi-Fi 下与电脑互传文件", "externaldrive.connected.to.line.below.fill", .blue)
        case .pdf: return ("PDF 工具", "整理、压缩、提取文字与识别扫描件", "doc.on.doc.fill", .red)
        case .notes: return ("笔记与转写", "文档摘要、音视频转写与字幕导出", "note.text", .indigo)
        case .imageText: return ("批量识字", "按图片顺序合并为一份笔记", "text.viewfinder", .toolboxTint)
        case .table: return ("提取表格", "图片或 PDF 转 Excel、CSV", "tablecells", .blue)
        case .toPDF: return (MediaJob.toPDF.rawValue, "按照片顺序合成一份 PDF", "photo.stack.fill", .orange)
        case .fromPDF: return (MediaJob.fromPDF.rawValue, "按页导出 PNG 图片", "doc.richtext.fill", .teal)
        case .compression: return ("按大小压缩", "设定图片或视频的大小上限", "arrow.down.right.and.arrow.up.left", .toolboxTint)
        case .conversion: return ("媒体转换", "视频转 GIF、主体抠图和图片转码", "photo.stack.fill", .orange)
        case .bluetooth: return ("蓝牙扫描", "查看附近设备的信号强度变化", "antenna.radiowaves.left.and.right", .blue)
        case .cad: return ("3D 文件", "STEP 光线与模型、IGES、STL、OBJ", "cube", .toolboxTint)
        case .optics: return ("光学文件", "Zemax、CODE V 截面与光路", "camera.aperture", .indigo)
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        case .nfc: return ("NFC 标签", "读取标签，写入文本或网址", "wave.3.right.circle.fill", .purple)
        #endif
        }
    }

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .documents: DocumentHub()
        case .copies: DocumentHub(history:true)
        case .download: LinkDownloadView()
        case .drive: DriveView()
        case .cad: CADView()
        case .optics: OpticsView()
        case .pdf: PDFWorkspace()
        case .notes: NoteWorkspace()
        case .imageText: NoteWorkspace(images: [])
        case .table: TableExtractorView()
        case .toPDF: MediaJob.toPDF.destination
        case .fromPDF: MediaJob.fromPDF.destination
        case .compression: CompressionView()
        case .conversion: MediaConversionView()
        case .bluetooth: BluetoothView()
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        case .nfc: NFCView()
        #endif
        }
    }
}

/// Two same-size destinations share a row. At large text sizes they use
/// the full-width list layout so descriptions never need to be truncated.
private struct ToolGroup: View {
    let title: String
    let first: Tool
    let second: Tool?
    let featured: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var hasRoomForTiles = true

    private var usesTiles: Bool { featured && second != nil && typeSize < .xxLarge && hasRoomForTiles }

    private var layout: AnyLayout {
        usesTiles
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(spacing: 0))
    }

    init(_ title: String, _ first: Tool, _ second: Tool?, featured: Bool = false) {
        self.title = title
        self.first = first
        self.second = second
        self.featured = featured
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.toolboxDetail)
                .padding(.leading, 16).accessibilityAddTraits(.isHeader)
            layout {
                link(first, tile: usesTiles)
                    .overlay(alignment: .bottom) {
                        if !usesTiles && second != nil {
                            Divider().padding(.leading, 52)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                if let second { link(second, tile: usesTiles) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, usesTiles ? 0 : 16)
            .padding(.vertical, usesTiles ? 0 : 4)
            .background {
                if !usesTiles {
                    Color.clear.panelSurface()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { geometry in
            // Leave at least 150 points for each tile and 12 between them.
            geometry.size.width >= 312
        } action: { hasRoomForTiles = $0 }
    }

    private func link(_ tool: Tool, tile: Bool) -> some View {
        let info = tool.info
        let icon = Image(systemName: info.symbol)
            .font(.system(size: tile ? 24 : 20, weight: .medium))
            .foregroundStyle(info.tint)
            .frame(width: tile ? 48 : 40, height: tile ? 48 : 40)
            .background(info.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: tile ? 15 : 12, style: .continuous))
            .accessibilityHidden(true)
        let arrow = Image(systemName: "chevron.right").font(.footnote.bold())
            .foregroundStyle(.tertiary).accessibilityHidden(true)
        let labels = VStack(alignment: .leading, spacing: 5) {
            Text(info.name).font(tile ? .headline : .body.weight(.semibold)).foregroundStyle(.primary)
            Text(info.detail).font(.subheadline).foregroundStyle(Color.toolboxDetail)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)

        return NavigationLink {
            tool.destination
        } label: {
            if tile {
                VStack(alignment: .leading, spacing: 12) {
                    HStack { icon; Spacer(); arrow }
                    labels
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(16).panelSurface()
            } else {
                HStack(spacing: 12) {
                    icon
                    labels
                    arrow
                }
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(PanelButtonStyle())
        .accessibilityIdentifier("tool-" + info.name)
    }
}
