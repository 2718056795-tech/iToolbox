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
    func load(_ items: [ImportItem], directory: URL, remaining: Int,
              progress: Progress) async -> (pages: [PDFLeaf], notice: String?) {
        var pages: [PDFLeaf] = []
        var issues = [String]()
        for item in items {
            if Task.isCancelled || progress.isCancelled { break }
            defer { progress.completedUnitCount += 1 }
            do {
                let space = remaining - pages.count
                guard space > 0 else { throw MediaFailure("工作区已达到 \(PDFBook.limit) 页上限。") }
                ImportTrace.mark("pdf-copy")
                let copy = try await item.copy(into: directory)
                ImportTrace.mark("pdf-inspect")
                var accepted = false
                defer { if !accepted { try? FileManager.default.removeItem(at: copy.url) } }
                let incoming = try PDFProcessor.inspect(copy.url, name: copy.name)
                guard incoming.count <= space else {
                    throw MediaFailure("共 \(incoming.count) 页，当前还可以添加 \(space) 页。")
                }
                try Task.checkCancellation()
                if progress.isCancelled { throw CancellationError() }
                pages.append(contentsOf: incoming)
                accepted = true
            } catch {
                if Task.isCancelled || progress.isCancelled { break }
                ImportTrace.mark("pdf-error")
                issues.append(item.describe(error))
            }
        }
        if Task.isCancelled || progress.isCancelled {
            ImportTrace.mark("pdf-cancel")
            return (pages, pages.isEmpty ? nil : "已停止导入，保留已验证的 \(pages.count) 页。")
        }
        guard !issues.isEmpty else { return (pages, nil) }
        let result = pages.isEmpty ? "" : "已导入 \(pages.count) 页，跳过 \(issues.count) 份文件。\n"
        let extra = issues.count > 2 ? "\n另有 \(issues.count - 2) 份未导入。" : ""
        return (pages, result + issues.prefix(2).joined(separator: "\n") + extra)
    }

    func write(_ pages: [PDFLeaf], mode: PDFOutput, directory: URL, progress: Progress) throws -> [MediaFile] {
        let outputs = try PDFProcessor.export(pages, as: mode, to: directory, progress: progress)
        guard !outputs.isEmpty else { throw MediaFailure("未生成文件。") }
        return try outputs.map(MediaFile.init)
    }
}

@MainActor
final class PDFSession: ObservableObject {
    @Published var book = PDFBook()
    @Published var failure: String?
    @Published var importIssue: String?
    @Published var output: PDFExport?
    @Published var action: DocumentLaunch?
    @Published private(set) var status = ""
    @Published private(set) var progress: Progress?
    @Published private(set) var isCancelling = false
    private var inputs = [MediaFolder]()
    private var counts: [URL: Int] = [:]
    private var task: Task<Void, Never>?
    private let worker = DocumentWorker()

    var busy: Bool { !status.isEmpty }

    func reset() {
        guard !busy else { return }
        book = PDFBook()
        inputs.removeAll()
        counts.removeAll()
        output = nil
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
            let folder = try MediaFolder()
            let tracker = Progress(totalUnitCount: Int64(items.count))
            if items.count > 1 { progress = tracker }
            let result = await worker.load(items, directory: folder.url,
                                           remaining: PDFBook.limit - book.pages.count, progress: tracker)
            importIssue = result.notice
            guard !result.pages.isEmpty else { return }
            try book.append(result.pages)
            ImportTrace.mark("pdf-ready")
            inputs.append(folder)
            for page in result.pages { counts[page.file, default: 0] += 1 }
        }
    }

    // A comparison against the whole source would misrepresent an extraction as compression.
    private func fullSourceSize(_ pages: [PDFLeaf]) -> Int64? {
        guard let first = pages.first, pages.count == counts[first.file],
              pages.enumerated().allSatisfy({ index, page in
                  page.file == first.file && page.index == index && page.rotation == 0
              }) else { return nil }
        return try? MediaFile(first.file).bytes
    }

    // A tool opened on selected pages must see edits, rotations and their current order.
    func prepare(_ tool: DocumentTool) {
        let pages = book.selected.isEmpty ? book.pages : book.selectedPages
        guard !pages.isEmpty, !busy else { return }
        if let first = pages.first, fullSourceSize(pages) != nil {
            action = DocumentLaunch(tool: tool, files: [first.file])
            return
        }
        run("正在整理 \(pages.count) 页…") { [self] in
            let folder = try MediaFolder()
            let tracker = Progress(totalUnitCount: Int64(pages.count))
            progress = tracker
            let files = try await worker.write(pages, mode: .combined, directory: folder.url, progress: tracker)
            try Task.checkCancellation()
            action = DocumentLaunch(tool: tool, files: files.map(\.url), sourceFolder: folder)
        }
    }

    func export(_ mode: PDFOutput) {
        let pages = book.selected.isEmpty ? book.pages : book.selectedPages
        guard !pages.isEmpty else { return }
        run("正在导出 \(pages.count) 页…") { [self] in
            let folder = try MediaFolder()
            let tracker = Progress(totalUnitCount: Int64(pages.count))
            progress = tracker
            let files = try await worker.write(pages, mode: mode, directory: folder.url, progress: tracker)
            try Task.checkCancellation()
            let original = mode == .compressed ? fullSourceSize(pages) : nil
            output = PDFExport(folder: folder, mode: mode, files: files, originalBytes: original)
        }
    }

    func edit(_ change: (inout PDFBook) throws -> Void) {
        guard !busy else { return }
        do { try change(&book) }
        catch { failure = error.localizedDescription }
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
