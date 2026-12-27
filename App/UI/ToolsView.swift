import SwiftUI

struct FileToolsView: View {
    @State private var query = ""
    @State private var shortcut: Tool?
    @State private var launch: DocumentLaunch?
    @AppStorage("document.pinned") private var pins = ""

    private var favorites: [Tool] {
        Tool.favorites(pins).filter { Tool.files.contains($0) }
    }

    private var rows: [Tool.FileRow] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return Tool.fileRows.compactMap { row in
            if key.isEmpty { return row }
            let matches = row.tools.filter { row.title.localizedCaseInsensitiveContains(key) || $0.matches(key) }
            guard let first = matches.first else { return nil }
            return Tool.FileRow(row.title, first, matches.dropFirst().first)
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            if rows.isEmpty { ContentUnavailableView.search(text: query) }
            ForEach(rows) { row in
                ToolGroup(row.title, row.first, row.second, featured: row.first == .download)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索文件工具")
        .toolbar {
            if !favorites.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(favorites, id: \.self) { tool in
                            Button(tool.info.name, systemImage: tool.info.symbol) {
                                if let request = tool.request { launch = request } else { shortcut = tool }
                            }
                        }
                    } label: { Label("常用工具", systemImage: "star.fill") }
                }
            }
        }
        .navigationDestination(item: $shortcut) { $0.destination }
        .sheet(item: $launch) { request in Composer(launch: request).environment(DocumentLibrary()) }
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
        ToolGroup("图片与视频", .compression, .conversion, featured: true)
        let radios = availableRadios
        if let first = radios.first {
            ToolGroup("附近设备", first, radios.dropFirst().first)
        }
        ToolGroup("3D 与光学", .cad, .optics)
    }
}

enum Tool: String {
    case scan, cards, copies, flows
    case download, drive, pdf, notes, imageText, table, compression, conversion, bluetooth, cad, optics
    #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
    case nfc
    #endif

    var info: (name: String, detail: String, symbol: String) {
        switch self {
        case .scan: return ("扫描文稿", "连续扫描、去灰底与增强", "doc.viewfinder")
        case .cards: return ("证件排版", "正反面排到 A4，添加用途水印", "person.text.rectangle")
        case .flows: return ("工作流", "组合步骤，重复处理文件", "square.stack.3d.up")
        case .copies: return ("本地副本", "处理记录、批量重命名与 ZIP", "folder")
        case .download: return ("链接下载", "公开视频、图集与 M3U8 点播", "arrow.down.circle")
        case .drive: return ("无线 U 盘", "同一 Wi-Fi 下与电脑互传文件", "externaldrive.connected.to.line.below")
        case .pdf: return ("PDF 工具", "图片互转、转 Word、整理、压缩与签名", "doc.on.doc")
        case .notes: return ("笔记与转写", "文档摘要、音视频转文字与字幕", "note.text")
        case .imageText: return ("批量识字", "识别多张图片，合并为一份笔记", "text.viewfinder")
        case .table: return ("提取表格", "PDF、图片转 Excel、CSV 或 Word 表格", "tablecells")
        case .compression: return ("按大小压缩", "设定图片或视频的大小上限", "arrow.down.right.and.arrow.up.left")
        case .conversion: return ("媒体转换", "抠图、转码、提取音频与实况照片转换", "photo.stack")
        case .bluetooth: return ("蓝牙扫描", "查看附近设备的信号强度变化", "antenna.radiowaves.left.and.right")
        case .cad: return ("3D 文件", "STEP 光线与模型、IGES、STL、OBJ", "cube")
        case .optics: return ("光学文件", "Zemax、CODE V 截面与光路", "camera.aperture")
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        case .nfc: return ("NFC 标签", "读取标签，写入文本或网址", "wave.3.right.circle")
        #endif
        }
    }

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .copies: LocalCopiesView()
        case .flows: WorkflowShelf()
        case .scan, .cards:
            if let request { Composer(launch: request).environment(DocumentLibrary()) }
        case .download: LinkDownloadView()
        case .drive: DriveView()
        case .cad: CADView()
        case .optics: OpticsView()
        case .pdf: PDFWorkspace()
        case .notes: NoteWorkspace()
        case .imageText: NoteWorkspace(images: [])
        case .table: TableExtractorView()
        case .compression: CompressionView()
        case .conversion: MediaConversionView()
        case .bluetooth: BluetoothView()
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        case .nfc: NFCView()
        #endif
        }
    }
}

// Each operation has one home. Older individual action pins now open that home.
extension Tool {
    struct FileRow: Identifiable {
        let title: String
        let first: Tool
        let second: Tool?
        var id: String { title }
        var tools: [Tool] { [first, second].compactMap { $0 } }

        init(_ title: String, _ first: Tool, _ second: Tool?) {
            self.title = title
            self.first = first
            self.second = second
        }
    }

    @MainActor static var fileRows: [FileRow] {
        [
            FileRow(DriveView.canTransfer ? "下载与传输" : "下载", .download, DriveView.canTransfer ? .drive : nil),
            FileRow("文档处理", .pdf, .notes),
            FileRow("文字与表格", .imageText, .table),
            FileRow("扫描与证件", .scan, .cards),
            FileRow("文件管理", .copies, .flows)
        ]
    }
    @MainActor static var files: [Self] { fileRows.flatMap(\.tools) }

    var request: DocumentLaunch? {
        switch self {
        case .scan: return DocumentLaunch(tool: .filter, scan: true)
        case .cards: return DocumentLaunch(tool: .cards)
        default: return nil
        }
    }

    static func owner(of action: DocumentTool) -> Tool {
        switch action {
        case .ocr: return .imageText
        case .table: return .table
        case .filter: return .scan
        case .cards: return .cards
        case .rename, .zip, .unzip, .store: return .copies
        case .compose, .jpg, .png, .long, .compress, .merge, .split, .extractText, .word, .searchable, .pages, .crop, .watermark, .sign, .redact, .ink: return .pdf
        }
    }

    func matches(_ query: String) -> Bool {
        let titles = DocumentTool.allCases.filter { Tool.owner(of: $0) == self }
            .map { $0.info.0 + " " + $0.info.1 }
        let aliases: [String]
        switch self {
        case .pdf:
            aliases = [MediaJob.toPDF.rawValue, MediaJob.fromPDF.rawValue, "文档转换", "PDF 转 TXT", "PDF 转 DOCX",
                       "图片合成 PDF", "PDF 转 JPEG", "PDF 转照片", "拆分 PDF", "压缩 PDF", "PDF 压缩",
                       "删除页面", "旋转页面", "页面排序", "PDF 识字", "扫描版 PDF", "PDF 水印", "PDF 签名",
                       "DOCX", "Word", "图文混排", "仅文字", "整页识字", "整页图片", "PDF 转 Word",
                       "转换体检", "质量体检", "原样对照", "涂黑", "脱敏", "遮盖隐私", "PDF 涂黑",
                       "对比", "差异", "比对", "合同对比", "diff", "PDF 差异",
                       "隐私", "元数据", "清除元数据", "metadata", "体检", "隐私体检",
                       "防盗印", "防盗水印", "watermark",
                       "页码", "编号", "page number", "PDF 页码", "PDF 专业页码",
                       "印章", "盖章", "签章", "stamp", "PDF 矢量印章"]
        // Bare "DOCX" opens PDF 转 Word. Table export stays under 表格转 Word.
        case .table: aliases = ["表格转 Word", "PDF 转 Excel", "图片转 Excel", "PDF 转表格", "XLSX"]
        case .imageText: aliases = ["OCR", "图片转文字", "文字识别"]
        case .notes: aliases = ["文档识字", "转写", "摘要", "字幕"]
        case .copies: aliases = ["文件管理", "历史记录", "解压缩", "文件重命名"]
        case .compression: aliases = ["图片压缩", "视频压缩", "按大小压缩"]
        default: aliases = []
        }
        let terms = [info.name, info.detail] + titles + aliases
        let key = query.filter { !$0.isWhitespace }
        return terms.contains { $0.filter { !$0.isWhitespace }.localizedCaseInsensitiveContains(key) }
    }

    static func favorites(_ stored: String) -> [Self] {
        var result: [Self] = []
        for key in stored.split(separator: ",").map(String.init) {
            let destination: Tool? = (key == "toPDF" || key == "fromPDF")
                ? .pdf : DocumentTool(rawValue: key).map { owner(of: $0) } ?? Self(rawValue: key)
            if let destination, !result.contains(destination) { result.append(destination) }
        }
        return result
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
    @State private var launch: DocumentLaunch?
    @AppStorage("document.pinned") private var pins = ""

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
                            Divider().padding(.leading, 48)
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
        .sheet(item: $launch) { request in Composer(launch: request).environment(DocumentLibrary()) }
        .onGeometryChange(for: Bool.self) { geometry in
            // Leave at least 150 points for each tile and 12 between them.
            geometry.size.width >= 312
        } action: { hasRoomForTiles = $0 }
    }

    private func link(_ tool: Tool, tile: Bool) -> some View {
        let info = tool.info
        let icon = Image(systemName: info.symbol)
            .font(.system(size: tile ? 24 : 20, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(Color.toolboxTint)
            .frame(width: tile ? 32 : 36, height: tile ? 36 : 40, alignment: tile ? .leading : .center)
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

        @ViewBuilder func content() -> some View {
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
        return Group {
            if tool.request != nil {
                Button { launch = tool.request } label: { content() }
            } else {
                NavigationLink { tool.destination } label: { content() }
            }
        }
        .buttonStyle(PanelButtonStyle())
        .accessibilityIdentifier("tool-" + info.name)
        .contextMenu {
            if Tool.files.contains(tool) {
                let current = Tool.favorites(pins)
                let active = current.contains(tool)
                Button(active ? "移出常用" : "添加到常用", systemImage: active ? "star.slash" : "star") {
                    pins = (active ? current.filter { $0 != tool } : current + [tool])
                        .map(\.rawValue).joined(separator: ",")
                }
            }
        }
    }
}
