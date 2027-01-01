import SwiftUI

struct FileToolsView: View {
    @State private var query = ""
    @State private var shortcut: Tool?
    @State private var launch: DocumentLaunch?
    @AppStorage("document.pinned") private var pins = ""

    private var favorites: [Tool] {
        Tool.favorites(pins).filter { $0.canPin }
    }

    var body: some View {
        let rows = Tool.fileRows(matching: query)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ToolboxScrollPage {
            if rows.isEmpty { ContentUnavailableView.search(text: query) }
            ForEach(rows) { row in
                ToolGroup(row, featured: !searching && row.tools.first == .copies, launch: $launch)
            }
        }
        .searchable(text: $query, prompt: "搜索文件与文档")
        .toolbar {
            if !favorites.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    FavoritesMenu(favorites: favorites, identifier: "file-favorites",
                                  shortcut: $shortcut, launch: $launch)
                }
            }
        }
        .navigationDestination(item: $shortcut) { $0.destination }
        .sheet(item: $launch) { request in Composer(launch: request).environment(DocumentLibrary()) }
    }
}

struct ToolsView: View {
    @State private var query = ""
    @State private var shortcut: Tool?
    @State private var launch: DocumentLaunch?
    @AppStorage("document.pinned") private var pins = ""

    private var favorites: [Tool] {
        Tool.favorites(pins).filter { $0.canPin }
    }

    var body: some View {
        let rows = Tool.toolRows(matching: query)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ToolboxScrollPage {
            if rows.isEmpty { ContentUnavailableView.search(text: query) }
            ForEach(rows) { row in
                ToolGroup(row, featured: !searching && row.tools.first == .download, launch: $launch)
            }
        }
        .searchable(text: $query, prompt: "搜索工具")
        .toolbar {
            if !favorites.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    FavoritesMenu(favorites: favorites, identifier: "tool-favorites",
                                  shortcut: $shortcut, launch: $launch)
                }
            }
        }
        .navigationDestination(item: $shortcut) { $0.destination }
        .sheet(item: $launch) { request in Composer(launch: request).environment(DocumentLibrary()) }
    }
}

private struct FavoritesMenu: View {
    @AppStorage("document.pinned") private var pins = ""
    @State private var editing = false
    let favorites: [Tool]
    let identifier: String
    @Binding var shortcut: Tool?
    @Binding var launch: DocumentLaunch?

    var body: some View {
        Menu {
            ForEach(favorites, id: \.self) { tool in
                Button(tool.info.name, systemImage: tool.info.symbol) {
                    if let request = tool.request { launch = request } else { shortcut = tool }
                }
                .accessibilityIdentifier("favorite-" + tool.rawValue)
            }
            Divider()
            Button(tr("编辑常用工具", "Edit Favorites"), systemImage: "list.bullet") { editing = true }
                .accessibilityIdentifier("edit-favorites")
        } label: { Label("常用工具", systemImage: "star.fill") }
        .accessibilityIdentifier(identifier)
        .sheet(isPresented: $editing) { FavoriteToolsEditor(stored: pins) }
    }
}

enum Tool: String {
    case scan, cards, copies, flows
    case copySearch, copyDuplicates, copyTags, copyFavorites, copyRecent, copyRename, copyZip, copyUnzip
    case pdfPages, pdfSplit, pdfCrop, pdfCompress, pdfWord, pdfSlides, pdfImages, pdfText, imagesPDF, pdfSearchable
    case pdfNumber, pdfStamp, pdfWatermark, pdfSign, pdfInk, pdfDiff, pdfPrivacy, pdfRedact
    case pdfBlank, pdfTitle, pdfNUp, pdfPaper, pdfMono, pdfParity, readCodes
    case download, drive, pdf, notes, imageText, table, compression, conversion, bluetooth, cad, optics
    #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
    case nfc
    #endif

    struct Info {
        let name: String
        let listIdentifier: String
        let detail: String
        let symbol: String
        let editor: DocumentTool?

        init(_ name: String, _ detail: String, _ symbol: String, editor: DocumentTool? = nil, listTitle: String? = nil) {
            self.name = listTitle ?? name
            // Keep existing automation identifiers when only the list title changes.
            self.listIdentifier = "tool-" + name
            self.detail = detail
            self.symbol = symbol
            self.editor = editor
        }

        init(_ editor: DocumentTool, _ detail: String, listTitle: String? = nil) {
            self.init(editor.name, detail, editor.symbol, editor: editor, listTitle: listTitle)
        }
    }

    var info: Info {
        switch self {
        case .scan: return .init("扫描文稿", "连续扫描、去灰底与增强", "doc.viewfinder", editor: .filter)
        case .cards: return .init("证件排版", "正反面排到 A4，添加用途水印", "person.text.rectangle", editor: .cards)
        case .flows: return .init("工作流", "组合步骤，重复处理文件", "square.stack.3d.up")
        case .copySearch: return .init(tr("全文搜索", "Full-text search"), "搜索本地副本正文", "doc.text.magnifyingglass")
        case .copyDuplicates: return .init(tr("查找重复文件", "Find duplicates"), "逐份校验内容", "doc.on.doc")
        case .copyTags: return .init(tr("文件标签", "File tags"), "按标签筛选副本", "tag")
        case .copyFavorites: return .init(tr("文件收藏", "Favorite files"), "查看收藏的副本", "star")
        case .copyRecent: return .init(tr("最近打开", "Recently opened"), "按打开时间查看副本", "clock")
        case .copyRename: return .init(.rename, "前缀与起始序号")
        case .copyZip: return .init(.zip, "将多份文件打包为通用 ZIP")
        case .copyUnzip: return .init(.unzip, "ZIP、7Z、RAR、TAR、GZ、XZ、BZ2 等")
        case .copies: return .init("本地副本", "全文搜索、查重、标签与批量重命名", "folder")
        case .download: return .init("链接下载", "公开视频、图集与 M3U8 点播", "arrow.down.circle")
        case .drive: return .init("无线 U 盘", "同一 Wi-Fi 下与电脑互传文件", "externaldrive.connected.to.line.below")
        case .pdf: return .init("PDF 工具", "图片互转、转 Word、整理、压缩与签名", "doc.on.doc")
        case .pdfPages: return .init("整理与合并 PDF", "排序、旋转、删除或提取页面", "rectangle.grid.2x2")
        case .pdfBlank: return .init(.insertBlank, tr("指定位置", "Choose a position"))
        case .pdfTitle: return .init(.runningTitle, tr("自定义文字", "Custom text"))
        case .pdfNUp: return .init(.nUp, tr("多页排到一张纸上", "Fit on one sheet"))
        case .pdfPaper: return .init(.uniformPaper, tr("纸张与打印预览", "Paper and print preview"))
        case .pdfMono: return .init(.monochrome, tr("生成黑白副本", "Make a grayscale copy"))
        case .pdfParity: return .init(.oddEven, tr("分开保存", "Save separately"))
        case .readCodes: return .init(.barcodes, tr("相机扫码，或从图片与 PDF 批量读取", "Scan with camera or read images and PDFs"))
        case .pdfImages: return .init(MediaJob.fromPDF.rawValue, "PNG、JPG、长图", "photo")
        case .imagesPDF: return .init(MediaJob.toPDF.rawValue, "排序、纸张、大小", "photo.stack")
        case .pdfNumber: return .init(tr("PDF 专业页码", "PDF page numbers"), "格式与位置", "number")
        case .pdfStamp: return .init(tr("PDF 矢量印章", "PDF stamp"), "状态章与签章", "seal")
        case .pdfDiff: return .init("PDF 差异对比", "原版与新版", "arrow.left.arrow.right")
        case .pdfPrivacy: return .init("PDF 隐私体检", "元数据与批注", "checkmark.shield")
        case .pdfWord: return .init(.word, "DOCX")
        case .pdfSlides: return .init(.slides, tr("每页一张幻灯片", "One slide per page"))
        case .pdfText: return .init(.extractText, "TXT")
        case .pdfSearchable: return .init(.searchable, "扫描件识字")
        case .pdfSplit: return .init(.split, "每页一个 PDF")
        case .pdfCrop: return .init(.crop, "调整页面边距")
        case .pdfCompress: return .init(.compress, "设定文件大小上限", listTitle: tr("PDF 指定大小压缩", "Compress PDF"))
        case .pdfWatermark: return .init(.watermark, "斜向平铺或单行")
        case .pdfSign: return .init(.sign, "在 PDF 上签字")
        case .pdfInk: return .init(.ink, "从图片提取")
        case .pdfRedact: return .init(.redact, "遮盖敏感内容")
        case .notes: return .init("笔记与转写", "文档摘要、音视频转文字与字幕", "note.text")
        case .imageText: return .init("批量识字", "识别多张图片，合并为一份笔记", "text.viewfinder")
        case .table: return .init("提取表格", "PDF、图片提取，CSV 与 Excel 互转", "tablecells")
        case .compression:
            return .init("按大小压缩", "设定图片或视频的大小上限", "arrow.down.right.and.arrow.up.left", listTitle: "图片与视频压缩")
        case .conversion: return .init("媒体转换", "抠图、转码、提取音频与实况照片转换", "photo.stack")
        case .bluetooth: return .init("蓝牙扫描", "查看附近设备的信号强度变化", "antenna.radiowaves.left.and.right")
        case .cad: return .init("3D 文件", "STEP 光线与模型、IGES、STL、OBJ", "cube")
        case .optics: return .init("光学文件", "Zemax、CODE V 截面与光路", "camera.aperture")
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        case .nfc: return .init("NFC 标签", "读取标签，写入文本或网址", "wave.3.right.circle")
        #endif
        }
    }

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .copies: LocalCopiesView()
        case .copySearch: LocalCopiesView(startingAt: .search)
        case .copyDuplicates: LocalCopiesView(startingAt: .duplicates)
        case .copyTags: LocalCopiesView(startingAt: .tags)
        case .copyFavorites: LocalCopiesView(startingAt: .favorites)
        case .copyRecent: LocalCopiesView(startingAt: .recent)
        case .flows: WorkflowShelf()
        case .pdfPages: PDFWorkspace(pagesOnly: true)
        case .pdfImages: MediaJob.fromPDF.destination
        case .imagesPDF: MediaJob.toPDF.destination
        case .pdfNumber: PDFPageNumberView()
        case .pdfStamp: PDFStampView()
        case .pdfDiff: PDFDiffView()
        case .pdfPrivacy: PDFPrivacyView()
        case .scan, .cards, .copyRename, .copyZip, .copyUnzip, .pdfSplit, .pdfCrop, .pdfCompress, .pdfWord, .pdfSlides, .pdfText, .pdfSearchable,
             .pdfBlank, .pdfTitle, .pdfNUp, .pdfPaper, .pdfMono, .pdfParity, .readCodes,
             .pdfWatermark, .pdfSign, .pdfInk, .pdfRedact:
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

extension Tool {
    struct FileRow: Identifiable {
        let title: String
        let tools: [Tool]
        var id: String { title }

        init(_ title: String, _ first: Tool, _ second: Tool?) {
            self.init(title, tools: [first, second].compactMap { $0 })
        }

        init(_ title: String, tools: [Tool]) {
            self.title = title
            self.tools = tools
        }
    }

    static let copyTools: [Tool] = [
        .copySearch, .copyDuplicates, .copyTags, .copyFavorites, .copyRecent, .copyRename
    ]

    static let pdfGroups = [
        FileRow("页面与压缩", tools: [.pdfPages, .pdfSplit, .pdfCrop, .pdfCompress]),
        FileRow("格式转换", tools: [.pdfWord, .pdfSlides, .pdfImages, .pdfText, .imagesPDF]),
        FileRow("识别与表格", tools: [.pdfSearchable, .table, .readCodes]),
        FileRow("排版与打印", tools: [.pdfBlank, .pdfTitle, .pdfNUp, .pdfPaper, .pdfMono, .pdfParity]),
        FileRow("标注与签署", tools: [.pdfNumber, .pdfStamp, .pdfWatermark, .pdfSign, .pdfInk]),
        FileRow("核对与隐私", tools: [.pdfDiff, .pdfPrivacy, .pdfRedact])
    ]

    /// Files tab: local file assets, LAN transfer, document processing, archive expert, and scanning/archiving.
    @MainActor static var fileRows: [FileRow] {
        [
            FileRow(DriveView.canTransfer ? "文件与传输" : "本地文件", .copies, DriveView.canTransfer ? .drive : nil),
            FileRow("文档处理", tools: [.pdf, .notes, .table]),
            FileRow("解压专家", tools: [.copyUnzip, .copyZip]),
            FileRow("扫描与归档", tools: [.scan, .cards, .flows])
        ]
    }

    @MainActor private static var availableRadios: [Tool] {
        var tools: [Tool] = []
        if BluetoothView.canScan { tools.append(.bluetooth) }
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        if NFCView.canRead { tools.append(.nfc) }
        #endif
        return tools
    }

    /// Tools tab: online media download & conversion, image recognition, nearby radios, and 3D/optics.
    @MainActor static var toolRows: [FileRow] {
        var rows: [FileRow] = [
            FileRow("媒体与下载", tools: [.download, .compression, .conversion]),
            FileRow("图像识别", tools: [.imageText, .readCodes])
        ]
        let radios = availableRadios
        if !radios.isEmpty {
            rows.append(FileRow("附近设备", tools: radios))
        }
        rows.append(FileRow("3D 与光学", .cad, .optics))
        return rows
    }

    @MainActor static var files: [Self] { fileRows.flatMap(\.tools) }
    @MainActor static var utilities: [Self] { toolRows.flatMap(\.tools) }
    @MainActor static var allEntries: [Self] { files + utilities }

    @MainActor var canPin: Bool {
        Tool.allEntries.contains(self) || Tool.copyTools.contains(self) || Tool.pdfGroups.contains { $0.tools.contains(self) }
    }

    @MainActor private static func filter(_ rows: [FileRow], matching key: String, prefix: String? = nil) -> [FileRow] {
        rows.compactMap { row in
            let title = prefix.map { "\($0) · \(row.title)" } ?? row.title
            if row.title.localizedCaseInsensitiveContains(key) {
                return FileRow(title, tools: row.tools)
            }
            let results = row.tools.flatMap { $0.results(for: key) }
            return results.isEmpty ? nil : FileRow(title, tools: results)
        }
    }

    @MainActor static func fileRows(matching query: String) -> [FileRow] {
        let key = ToolSearchQuery.key(query)
        guard !key.isEmpty else { return fileRows }
        if key == "pdf" { return [FileRow("文档处理", tools: [.pdf])] }
        if let group = pdfGroups.first(where: { $0.title == key }) { return [group] }
        let local = filter(fileRows, matching: key)
        let cross = filter(toolRows, matching: key, prefix: "工具")
        return local + cross
    }

    @MainActor static func toolRows(matching query: String) -> [FileRow] {
        let key = ToolSearchQuery.key(query)
        guard !key.isEmpty else { return toolRows }
        if key == "pdf" { return [FileRow("文件 · 文档处理", tools: [.pdf])] }
        if let group = pdfGroups.first(where: { $0.title == key }) { return [group] }
        let local = filter(toolRows, matching: key)
        let cross = filter(fileRows, matching: key, prefix: "文件")
        return local + cross
    }

    var request: DocumentLaunch? {
        info.editor.map { DocumentLaunch(tool: $0, scan: self == .scan) }
    }

    static func owner(of action: DocumentTool) -> Tool {
        switch action {
        case .slides: return .pdf
        case .ocr: return .imageText
        case .barcodes: return .readCodes
        case .insertBlank, .runningTitle, .nUp, .uniformPaper, .monochrome, .oddEven: return .pdf
        case .table: return .table
        case .filter: return .scan
        case .cards: return .cards
        case .rename, .store: return .copies
        case .zip: return .copyZip
        case .unzip: return .copyUnzip
        case .compose, .jpg, .png, .long, .compress, .merge, .split, .extractText, .word, .searchable, .pages, .crop, .watermark, .sign, .redact, .ink: return .pdf
        }
    }

    func matches(_ query: String) -> Bool {
        !results(for: ToolSearchQuery.key(query)).isEmpty
    }

    private func results(for key: String) -> [Tool] {
        if self == .copies {
            if key == "本地副本" || key == "副本" { return [.copies] }
            let children = Tool.copyTools.filter { $0.matchesTerm(key) }
            if !children.isEmpty { return children }
        }
        if self == .pdf {
            if key == "pdf" { return [.pdf] }
            // Actions shared with standalone entries keep one canonical search result.
            let children = Tool.pdfGroups.flatMap(\.tools).filter {
                $0 != .table && $0 != .readCodes && $0.matchesTerm(key)
            }
            if !children.isEmpty { return children }
        }
        return matchesTerm(key) ? [self] : []
    }

    private func matchesTerm(_ key: String) -> Bool {
        let aliases: [String]
        switch self {
        case .pdf: aliases = ["文档转换"]
        case .pdfPages:
            aliases = ["PDF 合并", "删除页面", "旋转页面", "页面排序", "页面提取", "提取页面", "整理页面"]
        case .pdfSplit: aliases = ["拆分 PDF", "PDF 拆分"]
        case .pdfCrop: aliases = ["裁剪 PDF", "PDF 裁剪"]
        case .pdfBlank: aliases = ["空白纸", "PDF 插页", "PDF 加页"]
        case .pdfTitle: aliases = ["页眉页脚", "页头", "页尾"]
        case .pdfNUp: aliases = ["两页合一", "二合一", "四合一", "拼版", "N-up", "2-up", "4-up"]
        case .pdfPaper: aliases = ["打印 PDF", "打印预览", "Print Preview", "缩放页面", "统一纸张", "A4", "AirPrint"]
        case .pdfMono: aliases = ["灰度", "黑白 PDF", "去色", "Grayscale"]
        case .pdfParity: aliases = ["单数页", "双数页", "奇数页", "偶数页"]
        case .readCodes:
            // Conversion queries should resolve directly without taking over a
            // generic Excel search, which belongs to the table reader.
            for source in ["qr", "qrcode", "barcode", "条形码", "扫码", "条码", "二维码"] {
                for event in ["转", "to"] where key == source + event + "excel" || key == source + event + "xlsx" {
                    return true
                }
            }
            let exports = ["扫码清单", "扫码转 Excel", "条码转 Excel", "二维码转 Excel", "扫码转 XLSX",
                           "二维码转 XLSX", "条码转 XLSX", "Barcode to Excel", "QR to Excel"]
            aliases = ["条形码", "扫码", "相机扫码", "扫一扫", "条码识别", "二维码识别", "QR code",
                       "Code 128", "条码扫描", "扫描二维码", "扫条码", "扫描条码", "相机识别", "Barcode"] +
                      (key == "excel" || key == "xlsx" ? [] : exports)
        case .pdfCompress: aliases = ["压缩 PDF", "PDF 压缩", "PDF 指定大小压缩"]
        case .pdfImages: aliases = ["PDF 转 JPEG", "PDF 转照片", "PDF to JPEG", "PDF to images", "PDF 转图像"]
        case .imagesPDF: aliases = ["图片合成 PDF", "照片转 PDF", "图像转 PDF", "JPG 转 PDF", "JPEG 转 PDF", "PNG 转 PDF"]
        case .pdfText: aliases = ["PDF 转 TXT", "PDF to TXT", "提取文字"]
        case .pdfSlides: aliases = ["PPTX", "PDF 转 PPT", "PDF 转 PowerPoint", "PDF to PPTX", "PDF to PowerPoint", "演示文稿", "幻灯片"]
        case .pdfWord:
            aliases = ["PDF 转 DOCX", "PDF to DOCX", "图文混排", "仅文字", "整页识字", "整页图片",
                       "转换体检", "质量体检", "原样对照"]
        case .pdfSearchable: aliases = ["PDF 识字", "扫描版 PDF", "PDF OCR"]
        case .pdfNumber: aliases = ["编号", "PDF page numbers", "PDF 页码", "PDF 专业页码"]
        case .pdfStamp: aliases = ["印章", "盖章", "签章", "PDF stamp", "PDF 印章", "PDF 矢量印章"]
        case .pdfWatermark: aliases = ["PDF 水印", "用途水印", "防盗印", "防盗水印"]
        case .pdfSign: aliases = ["PDF 签名"]
        case .pdfInk: aliases = ["提取签名"]
        case .pdfRedact: aliases = ["敏感号码", "手机号打码", "银行卡脱敏", "身份证号脱敏", "Redact numbers", "遮盖隐私", "PDF 涂黑", "PDF 脱敏"]
        case .pdfDiff: aliases = ["比对", "合同对比", "PDF diff", "PDF 对比"]
        case .pdfPrivacy: aliases = ["清除元数据", "PDF metadata", "PDF privacy"]
        case .table:
            aliases = ["图片转表格", "识别表格", "表格转 Word", "表格转 CSV", "PDF 转 Excel", "PDF 转 CSV", "图片转 Excel",
                       "PDF 转表格", "PDF 转 XLSX", "PDF to Excel", "PDF to CSV", "Word 表格", "CSV 转 Excel",
                       "Excel 转 CSV", "TSV 转 Excel", "TSV 转 XLSX", "CSV 转 XLSX", "XLSX 转 CSV", "CSV to Excel", "Excel to CSV"]
        case .imageText: aliases = ["OCR", "图片转文字", "文字识别"]
        case .notes:
            // Keep bare PDF/TXT queries with their existing canonical tool.
            let conversions = ["TXT 转 PDF", "Markdown 转 PDF", "MD 转 PDF", "笔记转 PDF",
                               "Text to PDF", "TXT to PDF", "Markdown to PDF"]
            aliases = ["文档识字", "转写", "摘要", "字幕", "Markdown"] +
                (key == "pdf" || key == "txt" ? [] : conversions)
        case .flows: aliases = ["自动化", "快捷指令", "Shortcuts", "批处理步骤"]
        case .copies: aliases = ["文件管理", "历史记录", "处理记录"]
        case .copySearch: aliases = ["全文搜索", "全文检索", "正文搜索", "全文查找", "检索文件"]
        case .copyDuplicates: aliases = ["查重", "重复文件", "重复检测"]
        case .copyTags: aliases = ["文件标签", "标签筛选"]
        case .copyFavorites: aliases = ["文件收藏", "收藏文件", "星标"]
        case .copyRecent: aliases = ["最近打开", "最近使用的文件"]
        case .copyRename: aliases = ["文件重命名", "批量改名", "批量文件名"]
        case .copyZip: aliases = ["创建压缩包", "压缩包", "打包", "ZIP 压缩"]
        case .copyUnzip: aliases = ["解压缩", "解压 ZIP", "解压专家", "7z", "7-Zip", "RAR", "RAR5",
                                    "TAR", "TGZ", "GZ", "GZIP", "BZ2", "XZ", "LZMA", "LZ4"]
        case .download: aliases = ["视频下载", "图集下载", "M3U8", "解析链接"]
        case .drive: aliases = ["局域网传输", "Wi-Fi 传文件", "电脑互传", "文件传输"]
        case .compression: aliases = ["图片压缩", "视频压缩", "按大小压缩"]
        case .conversion: aliases = ["抠图", "转码", "GIF", "提取音频", "实况照片", "Live Photo"]
        case .bluetooth: aliases = ["BLE", "信号强度", "附近设备"]
        case .cad: aliases = ["STEP", "IGES", "STL", "OBJ", "模型查看"]
        case .optics: aliases = ["Zemax", "CODE V", "光路", "镜头截面"]
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        case .nfc: aliases = ["近场通信", "写标签", "读标签"]
        #endif
        default: aliases = []
        }
        let info = self.info
        let actions: [DocumentTool]
        switch self {
        case .pdfPages: actions = [.merge, .pages]
        case .pdfImages: actions = [.png, .jpg, .long]
        case .imagesPDF: actions = [.compose]
        case .table, .imageText, .copies: actions = DocumentTool.allCases.filter { Tool.owner(of: $0) == self }
        default: actions = info.editor.map { [$0] } ?? []
        }
        let terms = [info.name, info.detail] + aliases + actions.flatMap { [$0.info.0, $0.info.1] }
        return terms.contains { $0.filter { !$0.isWhitespace }.localizedCaseInsensitiveContains(key) }
    }

    // New child pins use dedicated keys. Preserve the migration of legacy action pins.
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

/// Featured groups use colorful Apple-style cards (2-column pair, or 1+2 bento
/// for 3-item hero groups). Narrow widths, search results and large text fall
/// back cleanly to a single-column inset grouped list.
private struct ToolGroup: View {
    let row: Tool.FileRow
    let featured: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var rowIconEdge: CGFloat = 29
    @State private var hasRoomForTiles = true
    @Binding private var launch: DocumentLaunch?

    private var usesFeaturedPair: Bool { featured && row.tools.count == 2 && typeSize < .xxLarge && hasRoomForTiles }
    private var usesFeaturedBento: Bool { featured && row.tools.count == 3 && typeSize < .xxLarge && hasRoomForTiles }
    private var dividerInset: CGFloat { min(40, rowIconEdge) + 14 }

    init(_ row: Tool.FileRow, featured: Bool, launch: Binding<DocumentLaunch?>) {
        self.row = row
        self.featured = featured
        _launch = launch
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.toolboxDetail)
                .padding(.leading, 16)
                .accessibilityAddTraits(.isHeader)
            if usesFeaturedPair {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(row.tools, id: \.self) { tool in
                        link(tool, style: .tile)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else if usesFeaturedBento, let hero = row.tools.first {
                VStack(spacing: 12) {
                    link(hero, style: .hero)
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(row.tools.dropFirst()), id: \.self) { tool in
                            link(tool, style: .tile)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(row.tools, id: \.self) { tool in
                        link(tool, style: .row)
                            .overlay(alignment: .bottom) {
                                if tool != row.tools.last {
                                    Divider().padding(.leading, dividerInset)
                                        .allowsHitTesting(false).accessibilityHidden(true)
                                }
                            }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .panelSurface()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { geometry in
            // Leave at least 150 points for each tile and 12 between them.
            geometry.size.width >= 312
        } action: { hasRoomForTiles = $0 }
    }

    private enum CardStyle { case tile, hero, row }

    private func link(_ tool: Tool, style: CardStyle) -> some View {
        let info = tool.info
        let isFeatured = style != .row
        let icon = ToolIcon(tool: tool, tile: isFeatured)
        let arrow = Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary).accessibilityHidden(true)
        let labels = VStack(alignment: .leading, spacing: 4) {
            Text(info.name)
                .font(style == .row ? .body.weight(.semibold) : .headline)
                .foregroundStyle(.primary)
            Text(info.detail)
                .font(.subheadline)
                .foregroundStyle(Color.toolboxDetail)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)

        @ViewBuilder func content() -> some View {
            switch style {
            case .tile:
                VStack(alignment: .leading, spacing: 12) {
                    HStack { icon; Spacer(); arrow }
                    labels
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(16)
                .panelSurface(radius: 22)
            case .hero:
                HStack(spacing: 14) {
                    icon
                    labels
                    arrow
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .panelSurface(radius: 22)
            case .row:
                HStack(spacing: 14) {
                    icon
                    labels
                    arrow
                }
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
        }
        return ToolLink(tool: tool, launch: $launch, rowStyle: style == .row) { content() }
            .accessibilityIdentifier(info.listIdentifier)
    }
}

/// Reusable iOS Settings-style solid squircle badge carrying an SF Symbol in
/// crisp white, sized for featured tiles or grouped list rows.
struct CategoryIcon: View {
    let symbol: String
    let category: ToolboxCategory
    var tile = false
    @ScaledMetric(relativeTo: .body) private var rowEdge: CGFloat = 29
    @ScaledMetric(relativeTo: .body) private var tileEdge: CGFloat = 34
    @ScaledMetric(relativeTo: .body) private var rowSymbol: CGFloat = 14.5
    @ScaledMetric(relativeTo: .body) private var tileSymbol: CGFloat = 16.5

    private var edge: CGFloat {
        min(tile ? 46 : 40, tile ? tileEdge : rowEdge)
    }

    private var symbolSize: CGFloat {
        min(tile ? 22 : 19, tile ? tileSymbol : rowSymbol)
    }

    var body: some View {
        let corner: CGFloat = tile ? 9 : 7.5
        Image(systemName: symbol)
            .font(.system(size: symbolSize, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(Color.white)
            .frame(width: edge, height: edge)
            .background(
                category.fillColor,
                in: RoundedRectangle(cornerRadius: corner, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

/// iOS Settings-style solid squircle badge carrying the tool's existing SF Symbol.
struct ToolIcon: View {
    let tool: Tool
    var tile = false

    var body: some View {
        CategoryIcon(symbol: tool.info.symbol, category: tool.category, tile: tile)
    }
}

extension Tool {
    var category: ToolboxCategory {
        switch self {
        case .drive, .scan, .download, .bluetooth, .optics, .copyZip,
             .pdfPages, .pdfSplit, .pdfCrop, .pdfCompress:
            return .blue
        case .copies, .copySearch, .copyDuplicates, .copyTags, .copyFavorites, .copyRecent,
             .table, .imageText, .pdfSearchable:
            return .green
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        case .nfc:
            return .green
        #endif
        case .notes, .compression, .copyRename, .pdfNumber, .pdfStamp, .pdfWatermark, .pdfSign, .pdfInk:
            return .orange
        case .cards, .readCodes, .copyUnzip, .pdfWord, .pdfSlides, .pdfImages, .pdfText, .imagesPDF:
            return .indigo
        case .pdf, .conversion, .pdfDiff, .pdfPrivacy, .pdfRedact:
            return .red
        case .flows, .cad, .pdfBlank, .pdfTitle, .pdfNUp, .pdfPaper, .pdfMono, .pdfParity:
            return .slate
        }
    }

    var tint: Color { category.foregroundColor }
}

struct ToolLink<Label: View>: View {
    let tool: Tool
    @Binding var launch: DocumentLaunch?
    var rowStyle = false
    @ViewBuilder let label: () -> Label
    @AppStorage("document.pinned") private var pins = ""

    var body: some View {
        styledButton
            .contextMenu {
                if tool.canPin {
                    let current = Tool.favorites(pins)
                    let active = current.contains(tool)
                    Button(active ? "移出常用" : "添加到常用", systemImage: active ? "star.slash" : "star") {
                        let edited = active ? current.filter { $0 != tool } : current + [tool]
                        pins = Tool.updatedPins(edited, replacing: pins, available: Set(Tool.favoriteGroups.flatMap(\.tools)))
                    }
                }
            }
    }

    @ViewBuilder private var styledButton: some View {
        let base = Group {
            if let request = tool.request {
                Button { launch = request } label: { label() }
            } else {
                NavigationLink { tool.destination } label: { label() }
            }
        }
        if rowStyle {
            base.buttonStyle(ListRowButtonStyle())
        } else {
            base.buttonStyle(PanelButtonStyle())
        }
    }
}
