import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Each selected input and each export has a private directory. Retain the
/// directory as long as its URL is in use, even if the screen is dismissed.
final class PDFToolFile: Identifiable {
    let url: URL
    let pages: Int
    let name: String

    private init(_ url: URL, pages: Int, name: String? = nil) {
        self.name = name ?? url.lastPathComponent
        self.url = url
        self.pages = pages
    }

    deinit { DocumentDisk.clean(url.deletingLastPathComponent()) }

    static func load(_ item: ImportItem) async throws -> PDFToolFile {
        let folder = try DocumentDisk.job()
        do {
            let copy = try await item.copy(into: folder)
            try Task.checkCancellation()
            let pdf = try PDFProcessor.openForCopying(copy.url)
            guard pdf.pageCount <= PDFBook.limit else { throw PDFProcessor.Failure.limit }
            try DocumentDisk.verify(copy.url, pages: pdf.pageCount)
            return PDFToolFile(copy.url, pages: pdf.pageCount, name: copy.name)
        } catch {
            DocumentDisk.clean(folder)
            throw error
        }
    }

    static func write(_ name: String, pages: Int = 0, _ action: (URL) throws -> Void) throws -> PDFToolFile {
        let folder = try DocumentDisk.job()
        do {
            let url = folder.appendingPathComponent(try DocumentDisk.safe(name))
            try action(url)
            try Task.checkCancellation()
            try DocumentDisk.verify(url, pages: pages > 0 ? pages : nil)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
            return PDFToolFile(url, pages: pages)
        } catch {
            DocumentDisk.clean(folder)
            throw error
        }
    }
}

@MainActor
final class PDFToolSession: ObservableObject {
    enum Slot { case first, second }
    @Published var first: PDFToolFile?
    @Published var second: PDFToolFile?
    @Published var share: PDFToolFile?
    @Published var issue: String?
    @Published var presented = false
    @Published private(set) var busy = false
    private var slot = Slot.first
    private var active = UUID()
    private var cancelWork: (() -> Void)?

    func pick(_ target: Slot = .first) {
        guard !busy else { return }
        slot = target
        presented = true
    }

    // SwiftUI clears presented before onCompletion. The target lives separately.
    func selected(_ result: Result<URL, Error>, onLoad: @escaping () -> Void) {
        guard !busy else { return }
        do {
            let item = ImportItem.document(try result.get(), format: .pdf)
            let target = slot
            run({ try await PDFToolFile.load(item) }) { [weak self] file in
                if target == .first { self?.first = file } else { self?.second = file }
                onLoad()
            }
        } catch { issue = error.localizedDescription }
    }

    func run<T>(_ action: @escaping () async throws -> T, completion: @escaping (T) -> Void) {
        guard !busy else { return }
        let token = UUID()
        active = token
        busy = true
        issue = nil
        let work = Task.detached(priority: .userInitiated) { try await action() }
        cancelWork = { work.cancel() }
        Task { [weak self] in
            let result = await work.result
            guard let self, self.active == token else { return }
            self.busy = false
            self.cancelWork = nil
            switch result {
            case .success(let value): completion(value)
            case .failure(let error):
                if !(error is CancellationError) { self.issue = error.localizedDescription }
            }
        }
    }

    func cancel() {
        active = UUID()
        cancelWork?()
        cancelWork = nil
        busy = false
    }

    func exportReport(_ text: @escaping () -> String, named name: String) {
        run({
            try PDFToolFile.write(name) { url in
                try Data(text().utf8).write(to: url, options: [.atomic, .completeFileProtection])
            }
        }) { [weak self] in self?.share = $0 }
    }
}

extension View {
    @MainActor func pdfToolSession(_ job: PDFToolSession, onLoad: @escaping () -> Void = {}) -> some View {
        self.disabled(job.busy)
            .overlay {
                if job.busy {
                    HStack {
                        ProgressView()
                        Button(tr("取消", "Cancel")) { job.cancel() }.frame(minHeight: 44)
                    }
                    .padding(.horizontal).background(.regularMaterial, in: Capsule())
                }
            }
            .fileImporter(isPresented: Binding(get: { job.presented }, set: { job.presented = $0 }),
                          allowedContentTypes: [.pdf]) { job.selected($0, onLoad: onLoad) }
            .sheet(item: Binding(get: { job.share }, set: { job.share = $0 })) { file in
                MediaShare(files: [file.url])
            }
            .onDisappear { job.cancel() }
    }
}
