import Foundation
import Combine

struct PDFExport: Identifiable {
    let id = UUID()
    let folder: MediaFolder
    let mode: PDFOutput
    let files: [MediaFile]
    let originalBytes: Int64?

    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
}

// All document reads and writes run off the main actor. Only page references cross back.
private actor DocumentWorker {
    func load(_ items: [ImportItem], remaining: Int,
              progress: Progress) async -> (pages: [PDFLeaf], folders: [URL: MediaFolder], notice: String?) {
        var pages: [PDFLeaf] = []
        var folders = [URL: MediaFolder]()
        var issues = [String]()
        for item in items {
            if Task.isCancelled || progress.isCancelled { break }
            defer { progress.completedUnitCount += 1 }
            do {
                let space = remaining - pages.count
                guard space > 0 else { throw MediaFailure("工作区已达到 \(PDFBook.limit) 页上限。") }
                ImportTrace.mark("pdf-copy")
                // One lease per original. Removing the first document in a
                // batch must not keep it on disk for the life of the last.
                let folder = try MediaFolder()
                let copy = try await item.copy(into: folder.url)
                ImportTrace.mark("pdf-inspect")
                let incoming = try PDFProcessor.inspect(copy.url, name: copy.name)
                guard incoming.count <= space else {
                    throw MediaFailure("共 \(incoming.count) 页，当前还可以添加 \(space) 页。")
                }
                try Task.checkCancellation()
                if progress.isCancelled { throw CancellationError() }
                pages.append(contentsOf: incoming)
                folders[copy.url] = folder
            } catch {
                if Task.isCancelled || progress.isCancelled { break }
                ImportTrace.mark("pdf-error")
                issues.append(item.describe(error))
            }
        }
        if Task.isCancelled || progress.isCancelled {
            ImportTrace.mark("pdf-cancel")
            return (pages, folders, pages.isEmpty ? nil : "已停止导入，保留已验证的 \(pages.count) 页。")
        }
        guard !issues.isEmpty else { return (pages, folders, nil) }
        let result = pages.isEmpty ? "" : "已导入 \(pages.count) 页，跳过 \(issues.count) 份文件。\n"
        let extra = issues.count > 2 ? "\n另有 \(issues.count - 2) 份未导入。" : ""
        return (pages, folders, result + issues.prefix(2).joined(separator: "\n") + extra)
    }

    func write(_ pages: [PDFLeaf], mode: PDFOutput, directory: URL, progress: Progress,
               textStem: String? = nil) throws -> [MediaFile] {
        var outputs = try PDFProcessor.export(pages, as: mode, to: directory, progress: progress)
        guard !outputs.isEmpty else { throw MediaFailure("未生成文件。") }
        if mode == .text, let textStem {
            guard outputs.count == 1 else { throw DocumentIssue.write }
            outputs = try DocumentDisk.namePDFExports(outputs, stem: textStem, in: directory, progress: progress)
        }
        return try outputs.map(MediaFile.init)
    }
}

@MainActor
final class PDFSession: ObservableObject {
    @Published private(set) var book = PDFBook()
    @Published var failure: String?
    @Published var importIssue: String?
    @Published var output: PDFExport?
    @Published var action: DocumentLaunch?
    @Published var toolLaunch: PDFToolLaunch?
    @Published private(set) var status = ""
    @Published private(set) var progress: Progress?
    @Published private(set) var isCancelling = false
    private struct Source {
        let folder: MediaFolder
        var pages = [UUID]()
    }

    // Preserve occurrence identities as long as the workspace or undo can
    // reach them. Presented tools hold their own leases on the same folders.
    private var sources = [URL: Source]()
    private var task: Task<Void, Never>?
    private let worker = DocumentWorker()

    var busy: Bool { !status.isEmpty }

    func reset() {
        guard !busy else { return }
        book = PDFBook()
        sources.removeAll()
        output = nil
        action = nil
        toolLaunch = nil
        failure = nil
        importIssue = nil
    }

    func add(_ items: [ImportItem]) {
        guard !busy else { return }
        guard !items.isEmpty else {
            importIssue = "没有收到文件，请重新选择或从「文件」拷贝后粘贴。"
            return
        }
        importIssue = nil
        run("正在读取 PDF…", importing: true) { [self] in
            let tracker = Progress(totalUnitCount: Int64(items.count))
            if items.count > 1 { progress = tracker }
            let result = await worker.load(items, remaining: PDFBook.limit - book.pages.count, progress: tracker)
            importIssue = result.notice
            guard !result.pages.isEmpty else { return }
            var incoming = [URL: Source]()
            for page in result.pages {
                guard let folder = result.folders[page.file] else { throw DocumentIssue.invalid }
                incoming[page.file, default: Source(folder: folder)].pages.append(page.id)
            }
            let previous = book.retentionGeneration
            try book.append(result.pages)
            sources.merge(incoming) { _, added in added }
            reclaimSources(after: previous)
            ImportTrace.mark("pdf-ready")
        }
    }

    private var currentPages: [PDFLeaf] {
        book.selected.isEmpty ? book.pages : book.selectedPages
    }

    // Repeated or reordered occurrences cannot establish that an entire original
    // is selected. Privacy checks must use the untouched import, including its catalog.
    private func originalFolder(for pages: [PDFLeaf]) -> MediaFolder? {
        guard let first = pages.first, let source = sources[first.file],
              pages.count == source.pages.count,
              pages.enumerated().allSatisfy({ index, page in
                  page.file == first.file && page.index == index && page.rotation == 0
                      && page.id == source.pages[index]
              }) else { return nil }
        return source.folder
    }

    var canInspectOriginal: Bool { originalFolder(for: currentPages) != nil }

    private func fullSourceSize(_ pages: [PDFLeaf]) -> Int64? {
        guard let first = pages.first, originalFolder(for: pages) != nil else { return nil }
        return try? MediaFile(first.file).bytes
    }

    // File identity, not the label, distinguishes two imports with the same name.
    // Prefix the qualifier so it survives truncation for a longer output extension.
    private static func sourceStem(_ pages: [PDFLeaf], original: Bool) -> String {
        guard let first = pages.first, pages.allSatisfy({ $0.file == first.file }) else {
            return tr("整理后的页面", "Organized pages")
        }
        let stem = DocumentFilename.pdfStem(first.name) ?? tr("文档", "Document")
        return original ? stem : tr("选页-", "Selection-") + stem
    }

    func prepare(_ tool: DocumentTool) {
        prepareSource(originalOnly: false) { [weak self] url, folder, pages in
            let name = Self.sourceStem(pages, original: url == pages.first?.file)
            self?.action = DocumentLaunch(tool: tool, files: [url], sourceFolder: folder, pdfStem: name)
        }
    }

    func prepare(_ kind: PDFToolLaunch.Kind) {
        prepareSource(originalOnly: kind == .privacy) { [weak self] url, folder, pages in
            guard let first = pages.first else { return }
            let original = url == first.file
            let name = original ? first.name : tr("整理后的页面.pdf", "Organized pages.pdf")
            let input = PDFToolFile(workspaceURL: url, folder: folder, pages: pages.count,
                                    name: name, isSelection: !original)
            self?.toolLaunch = PDFToolLaunch(kind: kind, input: input)
        }
    }

    // Both the composer and dedicated tools see one snapshot in workspace order.
    private func prepareSource(originalOnly: Bool, deliver: @escaping (URL, MediaFolder, [PDFLeaf]) -> Void) {
        let pages = currentPages
        guard let first = pages.first, !busy else { return }
        failure = nil
        if let folder = originalFolder(for: pages) {
            deliver(first.file, folder, pages)
            return
        }
        guard !originalOnly else {
            failure = tr("隐私体检需要同一份完整、未调整的原始 PDF。请按原顺序选中它的全部页面。",
                         "Privacy checks require one complete, unedited PDF. Select all its pages in their original order.")
            return
        }
        run(tr("正在整理 \(pages.count) 页…", "Preparing \(pages.count) pages…")) { [self] in
            let folder = try MediaFolder()
            let tracker = Progress(totalUnitCount: Int64(pages.count))
            progress = tracker
            let files = try await worker.write(pages, mode: .combined, directory: folder.url, progress: tracker)
            try PDFProcessor.check(tracker)
            guard files.count == 1, let file = files.first else { throw DocumentIssue.write }
            deliver(file.url, folder, pages)
        }
    }

    func export(_ mode: PDFOutput) {
        let pages = currentPages
        guard !pages.isEmpty else { return }
        run("正在导出 \(pages.count) 页…") { [self] in
            let folder = try MediaFolder()
            let tracker = Progress(totalUnitCount: Int64(pages.count))
            progress = tracker
            let stem = mode == .text ? Self.sourceStem(pages, original: originalFolder(for: pages) != nil) : nil
            let files = try await worker.write(pages, mode: mode, directory: folder.url, progress: tracker, textStem: stem)
            try Task.checkCancellation()
            let original = mode == .compressed ? fullSourceSize(pages) : nil
            output = PDFExport(folder: folder, mode: mode, files: files, originalBytes: original)
        }
    }

    func edit(_ change: (inout PDFBook) throws -> Void) {
        guard !busy else { return }
        let previous = book.retentionGeneration
        defer { reclaimSources(after: previous) }
        do { try change(&book) }
        catch { failure = error.localizedDescription }
    }

    private func reclaimSources(after previous: UInt64) {
        guard book.retentionGeneration != previous, !sources.isEmpty else { return }
        let retained = book.retainedFiles
        // Releasing a folder removes only our staged copy, never a provider
        // URL. Any active document action still owns that same folder.
        sources = sources.filter { retained.contains($0.key) }
    }

    private func run(_ title: String, importing: Bool = false, action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        status = title
        failure = nil
        task = Task {
            defer { status = ""; progress = nil; isCancelling = false; task = nil }
            do {
                try Task.checkCancellation()
                try await action()
            } catch {
                guard !Task.isCancelled else { return }
                if importing { importIssue = error.localizedDescription }
                else { failure = error.localizedDescription }
            }
        }
    }

    func cancel() {
        guard let task, !isCancelling else { return }
        isCancelling = true
        progress?.cancel()
        task.cancel()
    }
}
