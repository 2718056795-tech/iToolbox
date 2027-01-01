import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct CompressionView: View {
    @State private var mode = MediaJob.imageSize
    @StateObject private var imageSession = MediaSession()
    @StateObject private var videoSession = MediaSession()

    var body: some View {
        let selection = Binding(get: { mode }, set: { next in
            guard !imageSession.busy, !videoSession.busy else { return }
            mode = next
        })
        // Only the form changes identity. Keep the moving lens and the two
        // original file selections alive while switching between modes.
        VStack(spacing: 0) {
            GlassTabs("原件类型", selection: selection, options: [.imageSize, .movieSize],
                      title: { $0 == .imageSize ? "图片" : "视频" })
                .disabled(imageSession.busy || videoSession.busy)
                .padding(.horizontal, 20).padding(.top, 8)
                .accessibilityIdentifier("compression-mode")
            MediaWorkbench(mode: mode, retaining: mode == .imageSize ? imageSession : videoSession)
                .id(mode)
        }
        .background(ToolboxBackdrop())
        .navigationTitle("按大小压缩")
    }
}

struct MediaConversionView: View {
    var body: some View {
        List {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-itb-media-fixture") {
                MediaOperationSample()
            }
            #endif
            Section("图片") {
                links([.cutout, .jpg, .png, .rename])
            }
            Section("视频") {
                links([.videoGIF, .audio])
            }
            Section("实况照片") {
                links([.liveMovie, .liveGIF])
            }
        }
        .toolboxList()
        .navigationTitle("媒体转换")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func links(_ jobs: [MediaJob]) -> some View {
        ForEach(jobs, id: \.self) { job in
            NavigationLink {
                job.destination
            } label: {
                HStack(spacing: 14) {
                    CategoryIcon(symbol: job.icon, category: job.category)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.rawValue)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(job.shortDetail)
                            .font(.subheadline)
                            .foregroundStyle(Color.toolboxDetail)
                    }
                    .multilineTextAlignment(.leading)
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("media-" + job.rawValue)
        }
    }
}

enum MediaJob: String {
    case imageSize = "压缩图片", movieSize = "压缩视频"
    case cutout = "主体抠图"
    case jpg = "图片转 JPG", png = "图片转 PNG"
    case toPDF = "多图转 PDF", fromPDF = "PDF 转图片", rename = "批量重命名图片"
    case videoGIF = "视频转 GIF", audio = "视频提取音频"
    case liveMovie = "实况照片转视频", liveGIF = "实况照片转 GIF"

    @MainActor @ViewBuilder var destination: some View {
        if self == .videoGIF {
            VideoGIFWorkspace().navigationTitle(rawValue)
        } else {
            MediaWorkbench(mode: self).navigationTitle(rawValue)
        }
    }

    var icon: String {
        switch self {
        case .imageSize, .movieSize: return "arrow.down.right.and.arrow.up.left"
        case .cutout: return "person.crop.rectangle"
        case .jpg, .png: return "photo"
        case .toPDF, .fromPDF: return "doc.richtext"
        case .rename: return "character.cursor.ibeam"
        case .liveMovie, .liveGIF: return "livephoto"
        case .videoGIF: return "play.rectangle.on.rectangle"
        case .audio: return "waveform"
        }
    }

    var category: ToolboxCategory {
        switch self {
        case .cutout, .audio: return .indigo
        case .jpg, .imageSize: return .blue
        case .png, .liveGIF: return .green
        case .rename, .liveMovie, .movieSize: return .orange
        case .videoGIF, .toPDF, .fromPDF: return .red
        }
    }

    var shortDetail: String {
        switch self {
        case .imageSize: return "按目标大小压缩 JPG"
        case .movieSize: return "按目标大小压缩 MP4"
        case .cutout: return "离线识别主体，导出透明 PNG"
        case .jpg: return "支持 HEIC，透明底自动填白"
        case .png: return "支持 HEIC，保留透明通道"
        case .toPDF: return "多图按序合并为 PDF"
        case .fromPDF: return "逐页导出 PNG、JPG 或长图"
        case .rename: return "按序批量编号，保留原格式"
        case .videoGIF: return "截取最多 12 秒无声循环动图"
        case .audio: return "提取视频音轨为 M4A"
        case .liveMovie: return "提取配对视频片段"
        case .liveGIF: return "转为无声循环 GIF"
        }
    }

    var details: String {
        switch self {
        case .imageSize: return "逐步降低 JPG 质量和分辨率。动图只取首帧，透明区域填白。"
        case .movieSize: return "尝试将完整视频转为 MP4，必要时降低分辨率。耗时取决于视频长度，请保持前台。"
        case .cutout: return "在本机识别全部主体，保留原构图。可批量选择，动图只取静态画面。"
        case .jpg: return "支持 HEIC 等图片。导出首帧为 JPG，透明区域填白。长边最多 6144 像素。"
        case .png: return "支持 HEIC 等图片。导出首帧为 PNG，保留透明区域。长边最多 6144 像素。"
        case .toPDF: return "按选择顺序生成 PDF。多页 TIFF 会按原页序展开。"
        case .fromPDF: return "可选择多份 PDF。按页导出 PNG、JPG 或将每份 PDF 拼为长图。"
        case .rename: return "按选择顺序编号，保留原格式与文件元数据。"
        case .liveMovie: return "提取实况照片配对的视频，可能保留位置等元数据。若原件在 iCloud，请联网。"
        case .liveGIF: return "提取实况照片的动态画面，生成无声 GIF。若原件在 iCloud，请联网。"
        case .videoGIF: return "从视频的任意位置截取最长 12 秒。在本机生成无声循环动图。"
        case .audio: return "将视频中的音轨导出为 M4A。"
        }
    }

    var isLive: Bool { self == .liveMovie || self == .liveGIF }
    var multi: Bool { self == .toPDF || self == .fromPDF || self == .rename || self == .cutout }
    var compresses: Bool { self == .imageSize || self == .movieSize }
    var fileFormat: ImportFormat {
        switch self {
        case .audio, .movieSize, .videoGIF: return .movies
        case .fromPDF: return .pdf
        default: return .images
        }
    }
    var inputType: UTType { fileFormat.contentTypes[0] }
}

struct MediaFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct MediaFile: Identifiable {
    private(set) var url: URL
    let bytes: Int64
    var selectionNumber: Int?
    fileprivate(set) var sourceName: String?
    var id: URL { url }
    var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal) }

    init(_ url: URL) throws {
        self.url = url
        // Measure the finished file. A URL may retain an earlier export's size.
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let amount = Int64(exactly: try file.seekToEnd()), amount > 0 else {
            throw MediaFailure("文件为空，无法继续。")
        }
        bytes = amount
    }

    /// A verified byte-for-byte copy can reuse the measured size.
    func copied(to destination: URL) -> Self {
        var copy = self
        copy.url = destination
        return copy
    }
}

/// Keep input copies and exports out of Documents. In-flight operations retain their own folder.
final class MediaFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Keep the directory alive for every displayed batch and any active share sheet.
struct MediaResult: Identifiable {
    let id: URL
    private(set) var folder: MediaFolder?
    let inputDirectory: URL?
    let background: SubjectBackground?
    var files: [MediaFile]
    var stored: Bool { folder == nil }
    fileprivate(set) var savedToPhotos = false

    init(folder: MediaFolder, inputDirectory: URL? = nil, background: SubjectBackground? = nil, files: [MediaFile]) {
        id = folder.url
        self.folder = folder
        self.inputDirectory = inputDirectory
        self.background = background
        self.files = files
    }

    init(savedPDF record: DocumentRecord) async throws {
        guard record.names.count == 1, let url = record.files.first, url.isPDF else { throw DocumentIssue.invalid }
        id = record.folder
        folder = nil
        inputDirectory = nil
        background = nil
        files = [try MediaFile(url)]
    }

    /// Keep the section identity (including its Photos receipt) across a
    /// local save. All subsequent previews and shares use the published URLs.
    mutating func use(_ record: DocumentRecord) {
        files = zip(files, record.files).map { $0.0.copied(to: $0.1) }
        folder = nil
    }
}

@MainActor
final class MediaSession: ObservableObject {
    @Published var inputs = [MediaFile]()
    @Published private(set) var results = [MediaResult]()
    @Published var size = ""
    @Published var multiplier = 1_000_000
    @Published var busy = false
    @Published private(set) var exporting = false
    @Published var exportFailure: String?
    var locked: Bool { busy || exporting }
    @Published var operationFailure: String?
    @Published private(set) var sourceIssue: String?
    @Published private(set) var needsSourceConfirmation = false
    var failure: String? { operationFailure ?? sourceIssue }
    @Published var status = "正在处理…"
    @Published private(set) var progress: Progress?
    @Published var importIssues = [String]()
    @Published var outputIssues = [String]()
    private var originals: MediaFolder?
    private(set) var latestResultID: URL?
    private(set) var work: Task<Void, Never>?

    // A failed replacement stays visible across format changes and exports
    // of the retained originals. Only a verified selection supersedes it.
    func reportPDFImportIssue(_ reason: String) {
        reportImportIssue(reason, fromPDF: true)
    }

    /// A new filename or target is not consent to process the old selection.
    /// PDF exports already show the retained, named sources beside their warning.
    func reportImportIssue(_ reason: String, fromPDF: Bool = false) {
        operationFailure = nil
        needsSourceConfirmation = !inputs.isEmpty && !fromPDF
        if needsSourceConfirmation { latestResultID = nil }
        sourceIssue = reason + (inputs.isEmpty ? "" : fromPDF
            ? tr(" 仍选用之前的文件。", " The previous selection is still in use.")
            : tr(" 已保留上次选择的原件。", " The previous originals are still available."))
    }

    func confirmOriginals() {
        guard !locked, !inputs.isEmpty, needsSourceConfirmation else { return }
        needsSourceConfirmation = false
    }

    private func didReplaceSources() {
        sourceIssue = nil
        needsSourceConfirmation = false
    }

    func importPDFs(_ items: [ImportItem]) {
        loadPDFs(count: items.count, snapshot: false) {
            let folder = try MediaFolder()
            var copies = [ImportItem.Copy]()
            for (index, item) in items.enumerated() {
                try Task.checkCancellation()
                do {
                    copies.append(try await item.copy(into: folder.url))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    let reason = (error as? ImportFailure)?.localizedDescription
                        ?? ImportFailure.unavailable.localizedDescription
                    throw PDFImageExport.FileFailure(index: index, name: PDFImageExport.displayName(item.name),
                                                     reason: reason)
                }
            }
            return (folder, copies)
        }
    }

    /// The workspace owns a private snapshot. Retain the lease without
    /// copying it again or using its storage UUID as the document title.
    func usePDFSnapshot(_ files: [URL], retainedBy folder: MediaFolder, pdfStem: String? = nil) {
        loadPDFs(count: files.count, snapshot: true) {
            let title = files.count == 1 ? pdfStem.map { $0 + ".pdf" } : nil
            return (folder, files.map { ($0, title ?? $0.lastPathComponent) })
        }
    }

    private func loadPDFs(count: Int, snapshot: Bool,
                          read: @escaping () async throws -> (MediaFolder, [ImportItem.Copy])) {
        guard !locked else { return }
        guard count > 0 else {
            reportPDFImportIssue(tr("没有收到文件，请重新选择。", "No files received. Select again."))
            return
        }
        operationFailure = nil
        status = snapshot ? tr("正在读取页面…", "Reading pages…") : tr("正在导入原件…", "Importing originals…")
        busy = true
        work = Task {
            defer { busy = false; work = nil }
            do {
                try Task.checkCancellation()
                let (folder, files) = try await read()
                guard files.count == count else { throw DocumentIssue.invalid }
                let prepared = try await Self.validatePDFs(files)
                try Task.checkCancellation()
                inputs = prepared
                originals = folder
                didReplaceSources()
                results = []
                outputIssues = []
                importIssues = []
                latestResultID = nil
            } catch {
                if Task.isCancelled || error is CancellationError {
                    if !snapshot { reportPDFImportIssue(tr("已取消导入。", "Import cancelled.")) }
                } else {
                    reportPDFImportIssue((error as? PDFImageExport.FileFailure)?.localizedDescription
                                         ?? DocumentIssue.invalid.localizedDescription)
                }
            }
        }
    }

    nonisolated private static func validatePDFs(_ files: [ImportItem.Copy]) async throws -> [MediaFile] {
        var prepared = [MediaFile]()
        for (index, copy) in files.enumerated() {
            try Task.checkCancellation()
            let name = PDFImageExport.displayName(copy.name)
            do {
                guard copy.url.isFileURL, copy.url.isPDF else { throw DocumentIssue.invalid }
                try await MediaInputValidation.check([copy.url], for: .fromPDF)
                var file = try MediaFile(copy.url)
                file.sourceName = name
                prepared.append(file)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let issue = PDFImageExport.safeError(error, fallback: .invalid)
                throw PDFImageExport.FileFailure(index: index, name: name, reason: issue.localizedDescription)
            }
        }
        return prepared
    }

    /// Invoked only after the editor has published successfully. Never leave
    /// a quick PDF in the current slot if the saved file becomes unreadable.
    func acceptLayout(_ record: DocumentRecord) async {
        guard !locked else { return }
        resetResults()
        exporting = true
        defer { exporting = false }
        do {
            let batch = try await MediaResult(savedPDF: record)
            publish(batch, partial: false)
        } catch { operationFailure = error.localizedDescription }
    }

    /// Lock before launching the task so a second tap or a format switch
    /// cannot replace the section that owns this export.
    @discardableResult
    func export(_ batch: MediaResult, operation: @escaping @MainActor () async throws -> Void) -> Task<Void, Never>? {
        guard !locked, results.contains(where: { $0.id == batch.id && $0.stored == batch.stored }) else { return nil }
        exporting = true
        exportFailure = nil
        return Task {
            defer { exporting = false }
            do { try await operation() }
            catch { exportFailure = error.localizedDescription }
        }
    }

    @discardableResult
    func store(_ batch: MediaResult, name: String, format: DocumentTool,
               repository: Repository = .shared) -> Task<Void, Never>? {
        guard !batch.stored else { return nil }
        return export(batch) {
            let urls = batch.files.map(\.url)
            let base = try DocumentOutputName.base(name, files: urls)
            let record = try await repository.publish(urls, name: base, operation: format.rawValue)
            if let index = self.results.firstIndex(where: { $0.id == batch.id }) {
                self.results[index].use(record)
            }
        }
    }

    var hasUnsavedResults: Bool {
        results.contains { !$0.stored && !$0.savedToPhotos }
    }

    func markPhotosSaved(for id: MediaResult.ID) {
        guard let index = results.firstIndex(where: { $0.id == id }) else { return }
        results[index].savedToPhotos = true
    }

    func clearInputs() {
        guard !locked else { return }
        inputs = []
        results = []
        latestResultID = nil
        operationFailure = nil
        sourceIssue = nil
        needsSourceConfirmation = false
        importIssues = []
        outputIssues = []
        originals = nil
    }

    func resetResults() {
        guard !locked else { return }
        results = []
        latestResultID = nil
        operationFailure = nil
        outputIssues = []
    }

    func settingsChanged() {
        guard !locked else { return }
        latestResultID = nil
        operationFailure = nil
    }

    private func publish(_ batch: MediaResult, partial: Bool) {
        latestResultID = batch.id
        guard partial else {
            results = [batch]
            return
        }
        // A partial retry supersedes only the files it actually regenerated.
        // Do not mix the previous background or a different selection with it.
        let replaced = Set(batch.files.compactMap(\.selectionNumber))
        let kept = results.compactMap { previous -> MediaResult? in
            guard previous.inputDirectory == batch.inputDirectory,
                  previous.background == batch.background else { return previous }
            var remaining = previous
            remaining.files.removeAll { file in
                file.selectionNumber.map(replaced.contains) == true
            }
            return remaining.files.isEmpty ? nil : remaining
        }
        results = [batch] + kept
    }

    struct Item {
        let index: Int
        let number: Int
    }

    func importSources(_ job: MediaJob, count: Int, labels: [String?] = [],
                       copy: @escaping (URL, Item?) async throws -> [URL]) {
        guard !locked else { return }
        if job == .fromPDF {
            loadPDFs(count: count, snapshot: false) {
                let folder = try MediaFolder()
                let paths = try await copy(folder.url, nil)
                return (folder, paths.map { ($0, $0.lastPathComponent) })
            }
            return
        }
        guard count > 0, job.multi || count == 1 else {
            reportImportIssue(count == 0 ? "没有收到文件，请重新选择。" : "请一次选择一份文件。")
            return
        }
        perform(importing: true, individually: job == .cutout ? count : nil,
                clearOnImport: job == .toPDF, validating: job, labels: labels) { folder, item in
            let paths = try await copy(folder, item)
            // Individual cutout copies are checked and cleaned in the item loop.
            guard item != nil || paths.count == count else { throw DocumentIssue.invalid }
            return paths
        }
    }

    func perform(importing: Bool, individually count: Int? = nil, background: SubjectBackground? = nil,
                 progress: Progress? = nil, clearOnImport: Bool = false,
                 validating job: MediaJob? = nil, labels: [String?] = [],
                 operation: @escaping (URL, Item?) async throws -> [URL]) {
        guard !locked, importing || !needsSourceConfirmation else { return }
        // Keep the current source and completed outputs until a replacement is ready.
        operationFailure = nil
        if !importing { outputIssues = [] }
        status = importing ? "正在导入原件…" : "正在处理…"
        self.progress = progress
        busy = true
        work = Task {
            defer {
                self.progress = nil
                busy = false
                work = nil
            }
            do {
                let folder = try MediaFolder()
                var files = [MediaFile]()
                if let count {
                    // Keep the original selection numbers across failed imports
                    // and cutouts. One image at a time bounds decoded memory.
                    var issues = [String]()
                    for index in 0..<count {
                        if Task.isCancelled { break }
                        let number = importing ? index + 1 : inputs[index].selectionNumber ?? (index + 1)
                        let action = importing ? "正在导入" : "正在抠图"
                        status = "\(action) \(index + 1)/\(count)"
                        do {
                            let paths = try await operation(folder.url, Item(index: index, number: number))
                            // A partial cutout batch keeps its directory. Remove only
                            // this item's rejected copy, never an earlier success.
                            var accepted = false
                            defer {
                                if !accepted {
                                    for path in paths where path.deletingLastPathComponent().path == folder.url.path
                                        && !files.contains(where: { $0.url == path }) {
                                        try? FileManager.default.removeItem(at: path)
                                    }
                                }
                            }
                            try Task.checkCancellation()
                            guard let url = paths.first, paths.count == 1 else { throw MediaFailure("没有生成图片。") }
                            if importing { try await MediaInputValidation.check(paths, for: .cutout) }
                            try Task.checkCancellation()
                            var file = try MediaFile(url)
                            file.selectionNumber = number
                            if importing && labels.indices.contains(index) {
                                file.sourceName = DocumentFilename.sourceLabel(labels[index])
                            }
                            files.append(file)
                            accepted = true
                        } catch is CancellationError where importing {
                            throw CancellationError()
                        } catch {
                            if Task.isCancelled { break }
                            issues.append("第 \(number) 张 · \(error.localizedDescription)")
                        }
                    }
                    if importing {
                        try Task.checkCancellation()
                        importIssues = issues
                    } else { outputIssues = issues }
                    let action = importing ? "导入" : "抠图"
                    if files.isEmpty {
                        let reason = Task.isCancelled ? "已停止\(action)。" : "本次\(action)未成功。"
                        if importing { reportImportIssue(reason) }
                        else { operationFailure = reason + (results.isEmpty ? "" : "已保留之前的结果。") }
                        return
                    }
                    if Task.isCancelled { operationFailure = "已停止\(action)，已完成 \(files.count) 张。" }
                } else {
                    let paths = try await operation(folder.url, nil)
                    try Task.checkCancellation()
                    if importing {
                        // Document-only callers can also supply a batch directly.
                        let mode = job ?? (paths.first?.isPDF == true ? .fromPDF : .toPDF)
                        try await MediaInputValidation.check(paths, for: mode)
                    }
                    files = try paths.enumerated().map { index, url in
                        try Task.checkCancellation()
                        var input = try MediaFile(url)
                        if importing && labels.indices.contains(index) {
                            input.sourceName = DocumentFilename.sourceLabel(labels[index])
                        }
                        return input
                    }
                }
                guard !files.isEmpty else { throw MediaFailure("没有生成文件。") }
                if importing {
                    try Task.checkCancellation()
                    if count == nil { importIssues = [] }
                    outputIssues = []
                    inputs = files
                    originals = folder
                    didReplaceSources()
                    // Keep a previous export on failure or cancellation, never
                    // show it as a result for a newly imported document.
                    if clearOnImport { results = [] }
                    latestResultID = nil
                } else {
                    let result = MediaResult(folder: folder, inputDirectory: originals?.url,
                                             background: background, files: files)
                    publish(result, partial: count.map { files.count < $0 } ?? false)
                }
            } catch {
                // A previous export is still shareable, but a failed retry
                // did not create it. Keep the input lease and receipt intact.
                let convertingPDF = !importing && inputs.first?.url.isPDF == true
                if convertingPDF { latestResultID = nil }
                if importing {
                    let cancelled = Task.isCancelled || error is CancellationError
                    reportImportIssue(cancelled ? tr("已取消导入。", "Import cancelled.") : error.localizedDescription)
                } else if Task.isCancelled || error is CancellationError {
                    operationFailure = "已取消处理。"
                } else if let problem = error as? PDFImageExport.FileFailure, inputs.indices.contains(problem.index) {
                    operationFailure = problem.message(using: inputs[problem.index].sourceName ?? problem.name)
                } else if convertingPDF {
                    operationFailure = PDFImageExport.safeError(error, fallback: .write).localizedDescription
                } else {
                    operationFailure = error.localizedDescription
                }
            }
        }
    }

    func cancel() { progress?.cancel(); work?.cancel() }
}

#if DEBUG && targetEnvironment(simulator)
@MainActor func verifyMediaReplacementRetention() async throws {
    let session = MediaSession()
    func waitForSession() async throws {
        for _ in 0..<100 {
            guard session.busy else { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw MediaFailure("媒体保留验证未完成。")
    }

    let sample = Imaging.canvas(CGSize(width: 16, height: 16)) { _ in }
    guard let data = sample.pngData() else { throw DocumentIssue.write }
    session.importSources(.png, count: 1) { folder, _ in
        let url = folder.appendingPathComponent("原件测试.png")
        try data.write(to: url)
        return [url]
    }
    try await waitForSession()
    session.perform(importing: false) { folder, _ in
        let url = folder.appendingPathComponent("结果测试")
        try Data([2]).write(to: url)
        return [url]
    }
    try await waitForSession()
    guard let original = session.inputs.first?.url, let result = session.results.first?.files.first?.url else {
        throw MediaFailure("缺少保留验证所需的原件或结果。")
    }

    session.settingsChanged()
    session.importSources(.png, count: 1) { _, _ in throw MediaFailure("模拟导入失败") }
    try await waitForSession()
    session.settingsChanged()
    guard session.sourceIssue != nil, session.needsSourceConfirmation else {
        throw MediaFailure("修改参数后丢失了换入失败提示。")
    }
    session.confirmOriginals()
    session.perform(importing: false) { _, _ in
        try await Task.sleep(for: .seconds(2))
        return []
    }
    session.cancel()
    try await waitForSession()
    guard session.inputs.first?.url == original, session.results.first?.files.first?.url == result,
          try Data(contentsOf: original) == data, try Data(contentsOf: result) == Data([2]) else {
        throw MediaFailure("失败或取消后未保留原件和上一次结果。")
    }
}
#endif

struct MediaWorkbench: View {
    let mode: MediaJob
    var downloads: [DownloadedFile] = []
    private var workspace: DocumentLaunch?
    @Environment(\.dismiss) private var dismiss
    @State private var layoutRequest: DocumentLaunch?
    @State private var pageImage = DocumentTool.png
    @State private var splitLong = false
    @State private var loadedDownloads = false
    private let ownsBackdrop: Bool
    @StateObject private var session: MediaSession
    @State private var photos = false
    @State private var documents: ImportRoute?
    @State private var share: MediaResult?
    @State private var confirmingClear = false
    @State private var confirmingClearInputs = false
    @State private var prefix = "图片"
    @State private var background = SubjectBackground.clear
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var editing: Bool

    init(mode: MediaJob, downloads: [DownloadedFile] = []) {
        self.init(mode: mode, downloads: downloads, retaining: nil)
    }

    init(pdfSelection: DocumentLaunch) {
        self.init(mode: .fromPDF)
        workspace = pdfSelection
        _pageImage = State(initialValue: pdfSelection.tool)
    }

    fileprivate init(mode: MediaJob, downloads: [DownloadedFile] = [], retaining session: MediaSession?) {
        self.mode = mode
        self.downloads = downloads
        ownsBackdrop = session == nil
        _session = StateObject(wrappedValue: session ?? MediaSession())
    }

    private var bytes: Int64? {
        guard let amount = Double(session.size.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let bytes = amount * Double(session.multiplier)
        guard bytes.isFinite, bytes >= 1, bytes <= 20_000_000_000 else { return nil }
        return Int64(bytes)
    }

    private var safeName: String {
        String(prefix.components(separatedBy: CharacterSet(charactersIn: "/:\\")
            .union(.controlCharacters)).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            .prefix(36))
    }

    private var importProblem: Binding<String?> {
        Binding(get: { session.sourceIssue }, set: { message in
            // Opening a folder is not evidence that a replacement succeeded.
            if let message { session.reportImportIssue(message, fromPDF: mode == .fromPDF) }
        })
    }

    @ViewBuilder private var currentSources: some View {
        let files = session.inputs
        let fallback = mode == .fromPDF ? tr("PDF 文件", "PDF file") : tr("上次的原件", "Previous file")
        if files.count == 1, let file = files.first {
            let name = file.sourceName ?? fallback
            Label(name, systemImage: mode == .fromPDF ? "doc.richtext" : "doc")
                .lineLimit(2).truncationMode(.middle).privacySensitive()
                .accessibilityElement(children: .ignore).accessibilityLabel(name)
                .accessibilityIdentifier(mode == .fromPDF ? "media-pdf-source" : "media-retained-source")
        } else if files.count > 1 {
            DisclosureGroup {
                ForEach(files.indices, id: \.self) { index in
                    let name = files[index].sourceName ?? fallback
                    let number = files[index].selectionNumber ?? index + 1
                    Text(verbatim: "\(number) · " + name)
                        .lineLimit(2).truncationMode(.middle).privacySensitive()
                }
            } label: {
                Label(tr("当前原件与顺序", "Current files and order"), systemImage: "doc.on.doc")
            }
        }
    }

    var body: some View {
        Form {
            Section {
                if mode != .fromPDF {
                    Button { photos = true } label: { Label("从相册选择", systemImage: "photo.on.rectangle") }
                        .accessibilityIdentifier("media-photos")
                }
                if let workspace {
                    if session.inputs.isEmpty && !session.busy {
                        Button(tr("重新读取页面", "Reload Pages")) { loadWorkspace(workspace) }
                    }
                } else if !mode.isLive {
                    Button { documents = .files } label: { Label("从文件选择", systemImage: "folder") }
                        .accessibilityValue(mode.fileFormat.label)
                        .accessibilityIdentifier("media-files")
                    ImportAlternatives(format: mode.fileFormat, route: $documents, receive: receive)
                }
                if let issue = session.sourceIssue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        .privacySensitive()
                        .accessibilityIdentifier(mode == .fromPDF ? "media-pdf-import-issue" : "media-import-issue")
                }
                if mode == .fromPDF || session.sourceIssue != nil { currentSources }
                if session.needsSourceConfirmation {
                    Button(tr("继续使用上次的原件", "Use Previous Originals")) { session.confirmOriginals() }
                        .accessibilityIdentifier("media-keep-originals")
                }
                if !session.inputs.isEmpty {
                    LabeledContent("已选 \(session.inputs.count) 个文件",
                                   value: ByteCountFormatter.string(fromByteCount: session.inputs.reduce(0) { $0 + $1.bytes }, countStyle: .decimal))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("media-file-count")
                }
            } header: {
                Text(workspace == nil ? tr("导入原件", "Import originals") : tr("当前 PDF", "Current PDF"))
            } footer: {
                if workspace == nil {
                    Text(mode == .toPDF && !downloads.isEmpty && session.inputs.map(\.url) == downloads.map(\.file.url)
                         ? "按原帖顺序合并所选图片，每张图片一页。" : mode.details)
                }
            }
            .disabled(session.busy)
            if !session.importIssues.isEmpty {
                CutoutIssues(title: "未能导入", items: session.importIssues)
            }
            options.disabled(session.busy)
            if mode == .toPDF {
                Button {
                    layoutRequest = DocumentLaunch(tool: .compose, files: session.inputs.map(\.url))
                } label: {
                    Label("调整顺序、纸张与大小", systemImage: "rectangle.stack")
                }
                .disabled(session.busy || session.needsSourceConfirmation)
                .accessibilityIdentifier("media-arrange")
            }
            Section {
                if session.busy {
                    if let progress = session.progress {
                        ProgressView(progress).monospacedDigit()
                    } else {
                        ProgressView(session.status).monospacedDigit()
                    }
                    Button("取消") { session.cancel() }
                } else {
                    Button(mode.compresses ? "开始压缩" : mode == .cutout ? "开始抠图" : "生成副本", action: generate)
                        .disabled(session.needsSourceConfirmation || session.inputs.isEmpty || (mode.compresses && bytes == nil) ||
                                  (mode == .rename && safeName.isEmpty))
                        .accessibilityIdentifier("media-generate")
                }
                if let failure = session.operationFailure {
                    Label(failure, systemImage: "exclamationmark.circle")
                        .foregroundStyle(Color.toolboxDanger)
                        .privacySensitive(mode == .fromPDF)
                }
            } footer: {
                if mode == .toPDF, !session.inputs.isEmpty, session.results.first?.stored == true {
                    Text(tr("下方可分享已保存的 PDF。重新快速生成将使用最初选择的图片顺序和默认纸张。",
                            "Share the saved PDF below. Quick generation uses the original selection order and default paper."))
                } else if mode == .toPDF || mode == .fromPDF {
                    Text(tr("点文件可预览。可填写文件名，留空则保留原名。", "Tap a file to preview it. Leave the name blank to keep the original names."))
                } else {
                    Text(mode == .cutout ? "整批抠图成功后会替换之前的结果。请在重新抠图或离开此页前保存需要的图片。" : "原件不会改动。离开此页前，请将需要的副本保存到“文件”。")
                }
            }
            if !session.outputIssues.isEmpty {
                CutoutIssues(title: "未能抠图", items: session.outputIssues)
            }
            ForEach(session.results) { batch in
                if mode == .fromPDF || mode == .toPDF {
                    MediaDocumentOutput(session: session, batch: batch,
                                        format: mode == .toPDF ? .compose : pageImage, share: $share)
                        .id(batch.id).disabled(session.busy)
                } else {
                    outputSection(batch).disabled(session.busy)
                }
            }
            if mode == .cutout, !session.results.isEmpty {
                Section {
                    Button("清除抠图结果", role: .destructive) { confirmingClear = true }
                        .disabled(session.busy)
                        .accessibilityIdentifier("cutout-clear")
                        .alert("清除本页全部临时抠图结果？原件和已保存的图片会保留。",
                               isPresented: $confirmingClear) {
                            Button("清除结果", role: .destructive) { session.resetResults() }
                            Button("取消", role: .cancel) {}
                        }
                }
            }
        }
        .disabled(session.exporting)
        .interactiveDismissDisabled(session.exporting)
        .navigationBarBackButtonHidden(session.exporting)
        .problem($session.exportFailure)
        .scrollContentBackground(.hidden)
        .background { if ownsBackdrop { ToolboxBackdrop() } }
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
            if workspace != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("完成", "Done")) { dismiss() }
                        .disabled(session.exporting).accessibilityIdentifier("pdf-output-close")
                }
            }
            if mode.compresses || mode == .rename {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { editing = false }
                }
            }
            if !session.inputs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        if session.hasUnsavedResults { confirmingClearInputs = true }
                        else { session.clearInputs() }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .tint(.red)
                    .disabled(session.locked)
                    .accessibilityLabel("清除已选文件")
                    .accessibilityIdentifier("media-trash")
                }
            }
        }
        .alert("清除已选文件和临时结果？", isPresented: $confirmingClearInputs) {
            Button("清除选择和结果", role: .destructive) { session.clearInputs() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("未保存的结果将无法恢复。原件和已保存的副本会保留。")
        }
        .onAppear {
            if let workspace, !loadedDownloads {
                loadedDownloads = true
                loadWorkspace(workspace)
                return
            }
            guard !loadedDownloads, !downloads.isEmpty else { return }
            loadedDownloads = true
            session.inputs = downloads.map(\.file)
        }
        .onChange(of: session.size) { session.settingsChanged() }
        .onChange(of: session.multiplier) { session.settingsChanged() }
        .onChange(of: prefix) { session.settingsChanged() }
        .sheet(isPresented: $photos) {
            MediaPicker(mode: mode, onSelection: receivePhotos).ignoresSafeArea()
        }
        .modifier(DocumentImport(route: $documents, format: mode.fileFormat, multiple: mode.multi,
                                 issue: importProblem, receive: receive))
        .sheet(item: $layoutRequest) { request in
            Composer(launch: request, onPublished: session.acceptLayout)
                .environment(DocumentLibrary())
        }
        .sheet(item: $share) { batch in MediaShare(files: batch.files.map(\.url), folder: batch.folder) }
        .onExitTool { session.cancel() }
    }

    private func loadWorkspace(_ request: DocumentLaunch) {
        guard let folder = request.sourceFolder else {
            session.reportPDFImportIssue(tr("当前页面已不可用，请重新选择。", "These pages are no longer available. Select them again."))
            return
        }
        session.usePDFSnapshot(request.files, retainedBy: folder, pdfStem: request.pdfStem)
    }

    private func outputSection(_ batch: MediaResult) -> some View {
        let previous = batch.id != session.latestResultID
        return Section {
            if previous, let fill = batch.background {
                Label("已保留 \(batch.files.count) 张 · \(fill.rawValue)背景", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("cutout-retained")
            } else {
                MediaSuccessLabel("已生成 \(batch.files.count) 个文件")
                if let fill = batch.background, fill != background {
                    Text("以下图片仍为\(fill.rawValue)背景。再次抠图即可应用新背景。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if [.jpg, .png, .cutout, .liveGIF].contains(mode), let folder = batch.folder {
                SaveImagesButton(files: batch.files, folder: folder) {
                    session.markPhotosSaved(for: batch.id)
                }
                .id(batch.id)
            }
            Button { share = batch } label: {
                Label(session.results.count > 1 ? "保存或分享本组" : "保存或分享全部", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("media-share")
            ForEach(batch.files) { output in
                ShareLink(item: output.url) {
                    ResponsiveRow {
                        if mode == .cutout { CutoutThumbnail(url: output.url) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(output.url.lastPathComponent)
                            Text("\(output.size) · \(output.bytes) 字节")
                                .monospacedDigit()
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityHint("打开系统分享面板")
            }
        } header: {
            Text(previous ? "先前的结果" : "实际输出")
        }
    }

    private func generate() {
        editing = false
        let files = session.inputs
        let format = pageImage
        let split = splitLong && format == .long
        let progress = mode == .fromPDF || mode == .toPDF ? Progress(totalUnitCount: 1) : nil
        let budget = bytes
        let name = safeName
        let job = mode
        let fill = background
        session.perform(importing: false, individually: job == .cutout ? files.count : nil,
                        background: job == .cutout ? fill : nil, progress: progress) { folder, item in
            let selection = item.map { [files[$0.index]] } ?? files
            return try await MediaProcessor.run(job, selection, budget, name, folder, background: fill,
                                                progress: progress, pdfFormat: format, splitLong: split)
        }
    }

    private func receivePhotos(_ results: [PHPickerResult]) {
        photos = false
        guard !results.isEmpty else { return }
        let job = mode
        session.importSources(job, count: results.count, labels: results.map { $0.itemProvider.suggestedName }) { folder, item in
            let selection = item.map { [results[$0.index]] } ?? results
            return try await MediaSources.photos(selection, job: job, in: folder, startingAt: item?.number ?? 0)
        }
    }

    private func receive(_ items: [ImportItem]) {
        let job = mode
        if job == .fromPDF {
            session.importPDFs(items)
            return
        }
        session.importSources(job, count: items.count, labels: items.map { $0.name }) { folder, item in
            try await MediaSources.documents(item.map { [items[$0.index]] } ?? items, in: folder,
                                             forArrangement: job == .toPDF)
        }
    }

    @ViewBuilder private var options: some View {
        if mode == .fromPDF {
            Section("输出格式") {
                Picker("图片格式", selection: Binding(
                    get: { pageImage },
                    set: { next in
                        guard !session.locked, next != pageImage else { return }
                        pageImage = next
                        // Clear the previous pages in the same turn as the
                        // format change. Waiting for onChange left the share
                        // button on screen after the user picked 长图.
                        session.resetResults()
                    }
                )) {
                    Text("PNG").tag(DocumentTool.png)
                    Text("JPG").tag(DocumentTool.jpg)
                    Text("长图").tag(DocumentTool.long)
                }.pickerStyle(.segmented).accessibilityIdentifier("media-pdf-format")
                if pageImage == .long {
                    LongImageOption(enabled: Binding(get: { splitLong }, set: { next in
                        guard !session.locked && splitLong != next else { return }
                        splitLong = next
                        session.resetResults()
                    }))
                }
            }
        } else if mode.compresses {
            Section {
                if typeSize.isAccessibilitySize {
                    sizeField
                    unitPicker
                } else {
                    HStack(spacing: 12) {
                        sizeField
                        unitPicker.frame(width: 112)
                    }
                }
            } header: {
                Text("目标大小")
            } footer: {
                if !session.size.isEmpty, bytes == nil {
                    Text("请输入有效的大小，上限为 20000 MB。")
                        .foregroundStyle(Color.toolboxDanger)
                } else {
                    Text("目标是文件大小上限。1 MB = 1000 KB，最多 20000 MB。未超过上限时保留原格式和元数据。")
                }
            }
        } else if mode == .cutout {
            CutoutOptions(background: $background, input: session.inputs.first)
        } else if mode == .rename {
            Section {
                TextField("文件名前缀", text: $prefix).focused($editing)
            } footer: {
                Text("首个文件名为 \(safeName)_001，自动过滤路径字符。")
            }
        }
    }

    private var sizeField: some View {
        TextField("目标大小", text: $session.size)
            .keyboardType(.decimalPad)
            .monospacedDigit()
            .focused($editing)
    }

    private var unitPicker: some View {
        GlassTabs("单位", selection: $session.multiplier, options: [1_000, 1_000_000],
                  title: { $0 == 1_000 ? "KB" : "MB" })
            .accessibilityIdentifier("compression-unit")
    }
}

struct MediaSuccessLabel: View {
    @Environment(\.dashboardMotionEnabled) private var motion
    @State private var revealed = false
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Label {
            Text(title).font(.subheadline.weight(.medium))
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.toolboxSuccess)
                .scaleEffect(motion && !revealed ? 0.75 : 1)
                .opacity(motion && !revealed ? 0.5 : 1)
        }
        .onAppear {
            withAnimation(motion ? .snappy(duration: 0.25) : nil) { revealed = true }
        }
    }
}

@MainActor
struct MediaShare: UIViewControllerRepresentable {
    // The activity may outlive the sheet. Release our reference on completion
    // even if UIKit keeps the controller or its completion handler around.
    @MainActor private final class Lifetime {
        var owners: [AnyObject]
        init(_ owners: [AnyObject]) { self.owners = owners }
    }

    let files: [URL]
    private let lifetime: Lifetime?

    init(files: [URL], folder: MediaFolder?) {
        self.init(files: files, retaining: folder.map { [$0] } ?? [])
    }

    // Some tools clean up in the file object's deinit, others own one
    // directory per result. URL alone never retains any of these owners.
    init(files: [URL], retaining owners: [AnyObject]) {
        self.files = files
        lifetime = owners.isEmpty ? nil : Lifetime(owners)
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        makeActivity()
    }

    func makeActivity() -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: files, applicationActivities: nil)
        if let lifetime {
            controller.completionWithItemsHandler = { _, _, _, _ in
                Task { @MainActor in lifetime.owners.removeAll() }
            }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
