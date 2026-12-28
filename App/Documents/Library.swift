import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

func tr(_ zh: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? zh : en
}
struct DocumentIssue: LocalizedError {
    let errorDescription: String?
    init(_ zh: String, _ en: String) { errorDescription = tr(zh, en) }
    static let invalid = DocumentIssue("文件为空、格式不符或已损坏。", "Empty, unsupported or damaged file.")
    static let write = DocumentIssue("无法验证输出，请检查可用空间。", "Output verification failed. Check free space.")
}
extension URL {
    var stem: String { deletingPathExtension().lastPathComponent }
    var isPDF: Bool { pathExtension.lowercased() == "pdf" }
    var isPhoto: Bool { UTType(filenameExtension: pathExtension)?.conforms(to: .image) == true }
    func bytes() throws -> Int {
        let info = try resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0 else {
            throw DocumentIssue.invalid
        }
        return size
    }
}
func sizeText(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .decimal) }

enum DocumentDisk {
    static let fm = FileManager.default
    static let root = URL.applicationSupportDirectory.appending(path: "DocumentLibrary")
    static let scratch = URL.temporaryDirectory.appending(path: "DocumentJobs")
    static func directory(_ location: URL) throws -> URL {
        var folder = location
        try fm.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder
    }
    static func job() throws -> URL { try directory(scratch.appending(path: UUID().uuidString)) }
    static func clean(_ url: URL) { try? fm.removeItem(at: url) }
    private static let nameLimit = DocumentFilename.limit
    private static let invalidName = DocumentIssue("请输入有效文件名。", "Enter a valid filename.")
    private static let nameTooLong = DocumentIssue(
        "文件名过长。请缩短名称，连同序号和扩展名最多 \(nameLimit) 个 UTF-8 字节。",
        "Filename too long. Shorten it to \(nameLimit) UTF-8 bytes or fewer, including the number and extension.")

    private static func checkedComponent(_ name: String) throws -> String {
        guard let value = try? DocumentFilename.component(name) else { throw invalidName }
        return value
    }
    static func safe(_ name: String) throws -> String {
        let value = try checkedComponent(name)
        guard value.utf8.count <= nameLimit else { throw nameTooLong }
        return value
    }

    static func available(_ folder: URL, _ name: String, _ ext: String, excluding names: Set<String> = [],
                          generated: Bool = false, suffix: String = "") throws -> URL {
        do {
            let candidate = try DocumentFilename.available(name, ext, suffix: suffix, generated: generated) { candidate in
                names.contains(candidate.lowercased()) || fm.fileExists(atPath: folder.appendingPathComponent(candidate).path)
            }
            return folder.appendingPathComponent(candidate)
        } catch DocumentFilename.Failure.tooLong { throw nameTooLong }
        catch { throw invalidName }
    }

    /// Name one PDF's generated images or text inside its fresh export job.
    /// The caller owns the job and discards it as a unit on failure or cancellation.
    static func namePDFExports(_ files: [URL], stem: String, in folder: URL, progress: Progress,
                               excluding names: Set<String> = []) throws -> [URL] {
        guard folder.isFileURL, !files.isEmpty else { throw DocumentIssue.write }
        let root = folder.resolvingSymlinksInPath().pathComponents
        return try files.enumerated().map { index, file in
            try PDFProcessor.check(progress)
            guard file.isFileURL, ["jpg", "jpeg", "png", "txt"].contains(file.pathExtension.lowercased())
            else { throw DocumentIssue.invalid }
            let parent = file.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
            guard parent.starts(with: root) else { throw DocumentIssue.invalid }
            _ = try file.bytes()
            let suffix = files.count > 1 ? String(format: "-%03d", index + 1) : ""
            if parent == root, file.stem == stem + suffix, file.lastPathComponent.utf8.count <= nameLimit,
               !names.contains(file.lastPathComponent.lowercased()) {
                _ = try safe(file.lastPathComponent)
                return file
            }
            let target = try available(folder, stem, file.pathExtension, excluding: names,
                                       generated: true, suffix: suffix)
            try fm.moveItem(at: file, to: target)
            return target
        }
    }

    static func importDestination(_ name: String, into folder: URL, excluding reserved: Set<String>,
                                  copiedExtension: String? = nil) throws -> URL {
        // An unnamed import can borrow the private copy's extension, never
        // its UUID. Don't treat controls, hidden names or paths as blanks.
        if let ext = copiedExtension {
            let rest = name.unicodeScalars.drop { $0.properties.generalCategory == .spaceSeparator }
            let blankStem = rest.startIndex != name.startIndex && !ext.isEmpty
                && String(rest).lowercased() == "." + ext.lowercased()
            if rest.isEmpty || blankStem {
                return try available(folder, tr("文档", "Document"), ext, excluding: reserved, generated: true)
            }
        }
        // Validate before URL parsing (which would discard a path prefix).
        // Apply the byte budget only after counting the extension and ordinal.
        let source = URL(fileURLWithPath: try checkedComponent(name), isDirectory: false)
        if let ext = copiedExtension, source.pathExtension.lowercased() != ext.lowercased() { throw invalidName }
        return try available(folder, source.stem, source.pathExtension, excluding: reserved, generated: true)
    }
    static func imported(_ url: URL, into folder: URL, pdfStem: String? = nil,
                         excluding names: Set<String> = []) throws -> URL {
        guard url.isFileURL, pdfStem == nil || url.isPDF else { throw DocumentIssue.invalid }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let target = try available(folder, pdfStem ?? url.stem, url.pathExtension, excluding: names, generated: true)
        var failure: NSError?
        var result: Result<URL, Error> = .failure(DocumentIssue.invalid)
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { source in
            result = Result {
                let n = try source.bytes()
                try fm.copyItem(at: source, to: target)
                guard try target.bytes() == n else { throw DocumentIssue.write }
                try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
                return target
            }
        }
        if let failure { throw failure }
        return try result.get()
    }
    static func verify(_ url: URL, pages: Int? = nil) throws {
        _ = try url.bytes()
        if url.isPDF {
            guard let pdf = CGPDFDocument(url as CFURL), pdf.isUnlocked, pdf.numberOfPages > 0,
                pages == nil || pages == pdf.numberOfPages
            else { throw DocumentIssue.write }
            for i in 1...pdf.numberOfPages {
                try Task.checkCancellation()
                guard pdf.page(at: i) != nil else { throw DocumentIssue.write }
            }
        } else if url.isPhoto {
            _ = try Imaging.decode(url, edge: 120)
        }
    }
}

// A whole batch becomes visible with one directory move.
struct DocumentRecord: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var operation: String
    var names: [String]
    // Build 52 and older records contain only id, date, operation and names.
    var labels: [String: LibraryLabels]?
    // While pending, names and labels still describe the complete original batch.
    var pendingRemoval: String?
    var root = DocumentDisk.root
    private enum CodingKeys: String, CodingKey { case id, date, operation, names, labels, pendingRemoval }

    var folder: URL { root.appending(path: id.uuidString) }
    var files: [URL] { names.map { folder.appendingPathComponent($0) } }
    var entries: [LibraryFile] {
        let title = DocumentTool(rawValue: operation)?.name ?? tr("工作流", "Workflow")
        return names.map { name in
            LibraryFile(id: .init(batch: id, name: name), url: folder.appendingPathComponent(name),
                        saved: date, operation: title, labels: labels?[name] ?? LibraryLabels())
        }
    }
}

actor Repository {
    static let shared = Repository()
    let root: URL
    private let removeFile: @Sendable (URL) throws -> Void

    init(root: URL = DocumentDisk.root,
         removeFile: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        self.root = root
        self.removeFile = removeFile
    }

    private func read(_ id: UUID) throws -> DocumentRecord {
        guard let record = try load(id) else { throw DocumentIssue.invalid }
        return record
    }

    private func load(_ id: UUID) throws -> DocumentRecord? {
        let folder = root.appending(path: id.uuidString)
        let manifest = folder.appending(path: ".record")
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              try manifest.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
        else { throw DocumentIssue.invalid }
        var item = try JSONDecoder().decode(DocumentRecord.self, from: Data(contentsOf: manifest))
        guard item.id == id, !item.names.isEmpty, item.names.allSatisfy(LibraryFile.validName),
              Set(item.names).count == item.names.count else { throw DocumentIssue.invalid }
        item.root = root
        if let name = item.pendingRemoval {
            guard item.names.contains(name) else { throw DocumentIssue.invalid }
            // A restart never repeats a deletion. If the file survived, roll back
            // the intent. Only a confirmed absence commits the manifest change.
            if try containsFile(name, in: item) {
                item.pendingRemoval = nil
                try write(item, in: folder)
            } else {
                return try finishRemoval(name, in: item)
            }
        }
        return item
    }

    func records() throws -> [DocumentRecord] {
        try inventory().records
    }

    func inventory() throws -> (records: [DocumentRecord], unreadable: Int) {
        let folders = try DocumentDisk.fm.contentsOfDirectory(
            at: DocumentDisk.directory(root), includingPropertiesForKeys: nil)
        var items = [DocumentRecord]()
        var unreadable = 0
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent), folder.lastPathComponent == id.uuidString
            else { continue }
            do {
                if let item = try load(id) { items.append(item) }
            } catch { unreadable += 1 }
        }
        return (items.sorted { $0.date > $1.date }, unreadable)
    }

    private func write(_ record: DocumentRecord, in folder: URL) throws {
        try JSONEncoder().encode(record).write(
            to: folder.appending(path: ".record"), options: [.atomic, .completeFileProtection])
    }

    func publish(_ urls: [URL], name: String?, operation: String, start: Int = 1) throws -> DocumentRecord {
        let tmp = try DocumentDisk.job()
        defer { DocumentDisk.clean(tmp) }
        let record = try prepareBatch(urls, in: tmp, name: name, operation: operation, start: start)
        try DocumentDisk.fm.moveItem(at: tmp, to: record.folder)
        return record
    }

    // Inbox deliveries use the same validation and manifest, but stage the
    // directory inside their receipt so the final move also records delivery.
    func prepareBatch(_ urls: [URL], in tmp: URL, name: String?, operation: String,
                      start: Int = 1, id: UUID = UUID()) throws -> DocumentRecord {
        guard (1...999_999).contains(start), !urls.isEmpty else { throw DocumentIssue.invalid }
        _ = try DocumentDisk.directory(root)
        var record = DocumentRecord(id: id, operation: operation, names: [], root: root)
        // The manifest and per-file labels use Swift string equality even on
        // volumes that allow two canonically equivalent spellings on disk.
        var reserved = Set<String>()
        for (i, url) in urls.enumerated() {
            try Task.checkCancellation()
            let base = name.map { DocumentOutputName.stem($0, count: urls.count, number: i + start) } ?? url.stem
            let dst = try DocumentDisk.available(tmp, base, url.pathExtension, excluding: reserved, generated: name == nil)
            try DocumentDisk.fm.copyItem(at: url, to: dst)
            try DocumentDisk.fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dst.path)
            guard try dst.bytes() == url.bytes() else { throw DocumentIssue.write }
            try DocumentDisk.verify(dst)
            reserved.insert(dst.lastPathComponent.lowercased())
            record.names.append(dst.lastPathComponent)
        }
        try write(record, in: tmp)
        try Task.checkCancellation()
        return record
    }

    enum Edit {
        case toggleFavorite, tags([String]), opened(Date), forget
    }

    // Always edit the latest manifest inside the actor. A stale row must never
    // bring back a removed sibling or overwrite another file's labels.
    func update(_ id: LibraryFile.ID, _ edit: Edit) throws {
        var batch = try read(id.batch)
        guard batch.names.contains(id.name) else { throw DocumentIssue.invalid }
        var labels = batch.labels ?? [:]
        var item = labels[id.name] ?? LibraryLabels()
        switch edit {
        case .toggleFavorite: item.favorite.toggle()
        case .tags(let tags):
            let clean = LibraryLabels.unique(tags)
            guard LibraryLabels.valid(clean) else {
                throw DocumentIssue("标签过长、过多或包含无效字符。", "Too many tags, invalid characters or a tag is too long.")
            }
            item.tags = clean
        case .opened(let date):
            let file = batch.folder.appendingPathComponent(id.name)
            _ = try file.bytes()
            item.lastOpened = date
        case .forget: item.lastOpened = nil
        }
        labels[id.name] = item == LibraryLabels() ? nil : item
        batch.labels = labels.isEmpty ? nil : labels
        try write(batch, in: batch.folder)
    }

    func clearRecent() throws {
        for var batch in try records() {
            guard var labels = batch.labels, labels.values.contains(where: { $0.lastOpened != nil }) else { continue }
            for key in labels.keys { labels[key]?.lastOpened = nil }
            labels = labels.filter { $0.value != LibraryLabels() }
            batch.labels = labels.isEmpty ? nil : labels
            try write(batch, in: batch.folder)
        }
    }

    private var historyURL: URL { root.appending(path: ".searches") }

    func history() throws -> LibrarySearchHistory {
        guard DocumentDisk.fm.fileExists(atPath: historyURL.path) else { return LibrarySearchHistory() }
        guard try historyURL.bytes() <= 64 * 1024 else { throw DocumentIssue.invalid }
        return try JSONDecoder().decode(LibrarySearchHistory.self, from: Data(contentsOf: historyURL))
    }

    enum HistoryEdit { case submit(String), remove(String), clear }

    @discardableResult
    func changeHistory(_ edit: HistoryEdit) throws -> LibrarySearchHistory {
        if case .clear = edit {
            if DocumentDisk.fm.fileExists(atPath: historyURL.path) { try DocumentDisk.fm.removeItem(at: historyURL) }
            return LibrarySearchHistory()
        }
        let previous = try history()
        var state = previous
        switch edit {
        case .submit(let query): state.submit(query)
        case .remove(let term): state.remove(term)
        case .clear: break
        }
        guard state != previous else { return state }
        _ = try DocumentDisk.directory(root)
        try JSONEncoder().encode(state).write(to: historyURL, options: [.atomic, .completeFileProtection])
        return state
    }

    private func containsFile(_ name: String, in record: DocumentRecord) throws -> Bool {
        let file = record.folder.appendingPathComponent(name)
        do {
            let attributes = try DocumentDisk.fm.attributesOfItem(atPath: file.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw DocumentIssue.invalid }
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        }
    }

    // A batch left by an older version might contain files missing from its
    // manifest. Never include those files in a confirmed row or batch deletion.
    private func checkContents(_ record: DocumentRecord) throws {
        let known = Set(record.names).union([".record"])
        let contents = try DocumentDisk.fm.contentsOfDirectory(atPath: record.folder.path)
        guard contents.allSatisfy(known.contains) else {
            throw DocumentIssue("此批次含未登记的文件，已停止删除。", "Deletion stopped because this batch contains unlisted files.")
        }
    }

    private func finishRemoval(_ name: String, in current: DocumentRecord) throws -> DocumentRecord? {
        var remaining = current
        remaining.pendingRemoval = nil
        remaining.names.removeAll { $0 == name }
        remaining.labels?[name] = nil
        if remaining.labels?.isEmpty == true { remaining.labels = nil }
        if remaining.names.isEmpty {
            try checkContents(remaining)
            try DocumentDisk.fm.removeItem(at: current.folder)
            return nil
        }
        try write(remaining, in: current.folder)
        return remaining
    }

    func remove(_ id: LibraryFile.ID) throws {
        var current = try read(id.batch)
        guard current.names.contains(id.name) else { throw DocumentIssue.invalid }
        if current.names.count == 1 { try checkContents(current) }
        let present = try containsFile(id.name, in: current)
        try Task.checkCancellation()
        current.pendingRemoval = id.name
        try write(current, in: current.folder)
        // Removing the file is the commit point. Both sides of it are recoverable
        // on the next read, even if the final atomic manifest write fails.
        if present {
            try removeFile(current.folder.appendingPathComponent(id.name))
        }
        _ = try finishRemoval(id.name, in: current)
    }

    func remove(_ record: DocumentRecord) throws {
        let current = try read(record.id)
        try checkContents(current)
        try DocumentDisk.fm.removeItem(at: current.folder)
    }

    func clear() throws {
        if root == DocumentDisk.root {
            let signatures = SignatureStore.local.folder
            if DocumentDisk.fm.fileExists(atPath: signatures.path) {
                try DocumentDisk.fm.removeItem(at: signatures)
            }
        }
        if DocumentDisk.fm.fileExists(atPath: root.path) {
            try DocumentDisk.fm.removeItem(at: root)
        }
        // The shared scratch directory also contains live scans and exports
        // in other windows. Jobs clean their own files, and the next launch
        // discards any directories abandoned by a terminated process.
    }
}

@MainActor @Observable final class DocumentLibrary {
    private(set) var records: [DocumentRecord] = []
    private(set) var files: [LibraryFile] = []
    private(set) var tags: [String] = []
    private(set) var fileRevision = 0
    private(set) var byID: [LibraryFile.ID: LibraryFile] = [:]
    private(set) var batches: [UUID: DocumentRecord] = [:]
    private(set) var history = LibrarySearchHistory()
    private(set) var tagRevision = 0
    private var loadID = UUID()
    var error: String?
    var selection: DocumentLaunch?
    var viewing: DocumentRecord?
    var preview: LibrarySearch.Hit?
    var quick: URL?
    var editing: LibraryFile?
    var removal: Removal?

    enum Removal {
        case file(LibraryFile), batch(DocumentRecord), all

        var title: String {
            switch self {
            case .file(let file):
                return tr("永久删除“\(file.id.name)”这一份本地副本？", "Permanently delete the local copy “\(file.id.name)”?")
            case .batch(let batch):
                return tr("永久删除本批全部 \(batch.names.count) 份副本？", "Permanently delete all \(batch.names.count) copies in this batch?")
            case .all:
                return tr("清除全部本地副本、处理记录、搜索记录和常用签名？此操作无法撤销。",
                          "Permanently clear local copies, processing and search history, and saved signatures?")
            }
        }
    }

    func reload() async {
        let token = UUID()
        loadID = token
        do {
            let inventory = try await Repository.shared.inventory()
            guard loadID == token else { return }
            let items = inventory.records
            if inventory.unreadable > 0 {
                error = tr("有 \(inventory.unreadable) 批副本暂时无法读取或恢复。请解锁设备、检查可用空间后重新打开本地副本。",
                           "Could not read or recover \(inventory.unreadable) batches. Unlock your device, check free space and reopen Local Copies.")
            }
            let entries = items.flatMap(\.entries)
            if files.map(\.id) != entries.map(\.id) { fileRevision += 1 }
            if !files.elementsEqual(entries, by: { $0.labels.tags == $1.labels.tags }) { tagRevision += 1 }
            records = items
            batches = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            files = entries
            byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
            tags = LibraryLabels.unique(files.flatMap { $0.labels.tags }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let searches = try await Repository.shared.history()
            if loadID == token { history = searches }
        } catch { if loadID == token { self.error = error.localizedDescription } }
    }

    func changeHistory(_ edit: Repository.HistoryEdit) {
        Task {
            do { history = try await Repository.shared.changeHistory(edit) }
            catch { self.error = error.localizedDescription }
        }
    }

    func change(_ id: LibraryFile.ID, _ edit: Repository.Edit) {
        perform { try await $0.update(id, edit) }
    }

    func clearRecent() { perform { try await $0.clearRecent() } }

    func erase(_ target: Removal) {
        perform { store in
            switch target {
            case .file(let file): try await store.remove(file.id)
            case .batch(let batch): try await store.remove(batch)
            case .all: try await store.clear()
            }
        }
    }

    private func perform(_ operation: @escaping (Repository) async throws -> Void) {
        Task {
            do { try await operation(.shared) } catch { self.error = error.localizedDescription }
            await reload()
        }
    }
}

struct DocumentLaunch: Identifiable {
    let id = UUID()
    var tool: DocumentTool
    var files: [URL] = []
    var scan = false
    var recipe: Recipe? = nil
    // Retain selected-page exports until the editor has its own copy.
    var sourceFolder: MediaFolder?
    // A single workspace input. Its private URL is intentionally unrelated to the displayed name.
    var pdfStem: String?
}
