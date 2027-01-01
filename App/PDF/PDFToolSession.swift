import PDFKit
import SwiftUI

/// Each selected input and each export has a private directory. Retain the
/// directory as long as its URL is in use, even if the screen is dismissed.
final class PDFToolFile: Identifiable, Sendable {
    let url: URL
    let pages: Int
    let name: String
    let isSelection: Bool
    private let workspaceFolder: MediaFolder?

    init(workspaceURL: URL, folder: MediaFolder, pages: Int, name: String, isSelection: Bool) {
        self.url = workspaceURL
        self.workspaceFolder = folder
        self.pages = pages
        self.name = name
        self.isSelection = isSelection
    }

    private init(_ url: URL, pages: Int, name: String? = nil) {
        workspaceFolder = nil
        isSelection = false
        self.name = name ?? url.lastPathComponent
        self.url = url
        self.pages = pages
    }

    deinit {
        // A workspace import may share its directory with unrelated documents.
        if workspaceFolder == nil { DocumentDisk.clean(url.deletingLastPathComponent()) }
    }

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
    enum Slot: Hashable { case first, second }
    private struct Request {
        let id: UUID
        let slot: Slot
    }
    @Published private var files: [Slot: PDFToolFile] = [:]
    @Published private(set) var replacementIssues: [Slot: String] = [:]
    // Only the picker row can display a retained file. Previews, reports and
    // exports must not treat a failed replacement as a successful selection.
    var first: PDFToolFile? { replacementIssues[.first] == nil ? files[.first] : nil }
    var second: PDFToolFile? { replacementIssues[.second] == nil ? files[.second] : nil }
    fileprivate func displayedFile(_ slot: Slot) -> PDFToolFile? { files[slot] }
    @Published var share: PDFToolFile?
    @Published var issue: String?
    @Published var route: ImportRoute?
    @Published private(set) var busy = false
    private var pending: Request?
    private var active = UUID()
    private var cancelWork: (() -> Void)?

    init(input: PDFToolFile? = nil) {
        files[.first] = input
    }

    func keepPrevious(_ slot: Slot) {
        guard !busy, route == nil, replacementIssues[slot] != nil else { return }
        if pending?.slot == slot { pending = nil }
        replacementIssues[slot] = nil
    }

    private func reject(_ slot: Slot, reason: String) {
        if files[slot] == nil {
            issue = reason
        } else {
            replacementIssues[slot] = reason
            share = nil
        }
    }

    func pick(_ target: Slot = .first, via route: ImportRoute = .files) {
        guard !busy else { return }
        pending = Request(id: route.id, slot: target)
        issue = nil
        self.route = route
    }

    func documentImport(onLoad: @escaping () -> Void = {}) -> DocumentImport {
        // Capture the original destination even if the folder sheet outlives
        // its picker. Read the route live so late cancellation cannot clear a replacement.
        let request = pending
        return DocumentImport(
            route: Binding(get: { self.route?.id == request?.id ? self.route : nil },
                           set: { self.route = $0 }), format: .pdf, multiple: false,
            issue: Binding(get: { self.issue }, set: { reason in
                guard let request, request.id == self.pending?.id, let reason else { return }
                self.pending = nil
                self.reject(request.slot, reason: reason)
            }),
            receive: { self.receive($0, for: request, onLoad: onLoad) })
    }

    func receive(_ items: [ImportItem], onLoad: @escaping () -> Void = {}) {
        receive(items, for: pending, onLoad: onLoad)
    }

    // DocumentImport clears its route before returning files. The pending
    // request remains valid through that handoff and is consumed only once.
    private func receive(_ items: [ImportItem], for request: Request?, onLoad: @escaping () -> Void) {
        guard !busy, request?.id == pending?.id else { return }
        pending = nil
        guard items.count == 1, let item = items.first else {
            let reason = tr("请选择一份 PDF。", "Choose one PDF.")
            if let request { reject(request.slot, reason: reason) }
            else { issue = reason }
            return
        }
        guard let request else { return }
        start({ try await PDFToolFile.load(item) }, replacing: request.slot) { [weak self] file in
            guard let self else { return }
            self.files[request.slot] = file
            self.replacementIssues[request.slot] = nil
            onLoad()
        }
    }

    func run<T>(_ action: @escaping () async throws -> T, completion: @escaping (T) -> Void) {
        guard replacementIssues.isEmpty, route == nil else { return }
        start(action, completion: completion)
    }

    private func start<T>(_ action: @escaping () async throws -> T, replacing slot: Slot? = nil,
                          completion: @escaping (T) -> Void) {
        guard !busy else { return }
        let token = UUID()
        active = token
        busy = true
        issue = nil
        // Once a file has actually been chosen, even stopping the copy must
        // not silently restore the previous input. Cancelling Files never gets here.
        if let slot, files[slot] != nil {
            replacementIssues[slot] = tr("新 PDF 未载入。", "The new PDF was not loaded.")
            share = nil
        }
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
                guard !(error is CancellationError) else { return }
                if let slot {
                    let reason = (error as? LocalizedError)?.errorDescription
                        ?? tr("无法读取 PDF，请检查文件是否完整且可访问。", "Check that the PDF is complete and accessible.")
                    self.reject(slot, reason: reason)
                } else {
                    self.issue = error.localizedDescription
                }
            }
        }
    }

    var hasSelection: Bool { first != nil || second != nil || !replacementIssues.isEmpty }

    func clear() {
        guard !busy else { return }
        files = [:]
        replacementIssues = [:]
        share = nil
        issue = nil
        route = nil
        pending = nil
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
            .modifier(job.documentImport(onLoad: onLoad))
            .sheet(item: Binding(get: { job.share }, set: { job.share = $0 })) { file in
                MediaShare(files: [file.url], retaining: [file])
            }
            .onExitTool { if job.busy { job.cancel() } }
            .toolbar {
                if job.hasSelection {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) { job.clear() } label: {
                            Image(systemName: "trash")
                        }
                        .tint(.red)
                        .accessibilityLabel(tr("清除已选 PDF", "Clear selected PDF"))
                        .accessibilityIdentifier("pdf-tool-trash")
                    }
                }
            }
    }
}

/// Single document and comparison tools use the same picker, with a folder
/// action tied to the same destination as the adjacent file button.
struct PDFToolInput: View {
    @ObservedObject var job: PDFToolSession
    var slot = PDFToolSession.Slot.first
    var title = "PDF"
    let identifier: String

    var body: some View {
        let file = job.displayedFile(slot)
        let problem = job.busy ? nil : job.replacementIssues[slot]
        VStack(alignment: .leading, spacing: 0) {
            if let problem {
                Label(tr("\(title) 未更换，已保留上次的文件。", "\(title) was not replaced. The previous file is retained."),
                      systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(identifier + "-retained")
                Text(verbatim: problem).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { job.pick(slot) } label: {
                HStack {
                    Text(title)
                    Spacer()
                    if problem != nil {
                        Text(tr("重新选择 PDF", "Choose PDF again"))
                    } else if let file {
                        details(file)
                    } else {
                        Text(tr("选择 PDF", "Choose PDF")).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier(identifier)
            if problem != nil, let file {
                Button { job.keepPrevious(slot) } label: {
                    HStack {
                        Text(tr("继续使用上次的文件", "Use previous file"))
                        Spacer()
                        details(file)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(title + " · " + tr("继续使用上次的文件", "Use previous file"))
                .accessibilityValue(file.name)
                .accessibilityIdentifier(identifier + "-keep")
            }
            Button { job.pick(slot, via: .folder) } label: {
                Label(tr("按文件夹筛选", "Filter by Folder"), systemImage: "line.3.horizontal.decrease.circle")
                    .font(.subheadline).frame(minHeight: 44)
            }
            .accessibilityLabel(title + " · " + tr("按文件夹筛选", "Filter by Folder"))
            .accessibilityIdentifier(identifier + "-folder")
        }
        .buttonStyle(.borderless)
    }

    private func details(_ file: PDFToolFile) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(verbatim: file.name).lineLimit(1).truncationMode(.middle)
            Text(tr("\(file.pages) 页", file.pages == 1 ? "1 page" : "\(file.pages) pages"))
                .font(.caption)
        }
        .foregroundStyle(.secondary)
    }
}
