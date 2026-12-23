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
    func load(_ urls: [URL], directory: URL, remaining: Int) async throws -> [PDFLeaf] {
        guard urls.count <= remaining else { throw MediaFailure("剩余可添加 \(remaining) 页。") }
        let copies = try await MediaSources.documents(urls, in: directory)
        var pages: [PDFLeaf] = []
        for (original, file) in zip(urls, copies) {
            try Task.checkCancellation()
            let incoming = try PDFProcessor.inspect(file, name: original.lastPathComponent)
            guard incoming.count <= remaining - pages.count else {
                throw MediaFailure("一次最多整理 \(PDFBook.limit) 页。当前还可以添加 \(remaining) 页。")
            }
            pages.append(contentsOf: incoming)
        }
        return pages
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
    @Published var output: PDFExport?
    @Published private(set) var status = ""
    @Published private(set) var progress: Progress?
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
    }

    func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        run("正在读取 PDF…") { [self] in
            let folder = try MediaFolder()
            let leaves = try await worker.load(urls, directory: folder.url,
                                               remaining: PDFBook.limit - book.pages.count)
            try Task.checkCancellation()
            try book.append(leaves)
            inputs.append(folder)
            for page in leaves { counts[page.file, default: 0] += 1 }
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

    private func run(_ title: String, action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        status = title
        failure = nil
        task = Task {
            defer { status = ""; progress = nil; task = nil }
            do {
                try Task.checkCancellation()
                try await action()
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    func cancel() {
        progress?.cancel()
        task?.cancel()
    }
}
