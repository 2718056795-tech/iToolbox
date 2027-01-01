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
    // Never persist a confirmation or restore it from an old manifest.
    var observed: LibraryStorage.Folder?
    private enum CodingKeys: String, CodingKey { case id, date, operation, names, labels, pendingRemoval }

    var folder: URL { root.appending(path: id.uuidString) }
    var files: [URL] { names.map { folder.appendingPathComponent($0) } }
    var entries: [LibraryFile] {
        let title = DocumentTool(rawValue: operation)?.name ?? tr("工作流", "Workflow")
        return names.map { name in
            LibraryFile(id: .init(batch: id, name: name, observed: observed?.copy(name)), url: folder.appendingPathComponent(name),
                        saved: date, operation: title, labels: labels?[name] ?? LibraryLabels())
        }
    }
}

actor Repository {
    static let shared = Repository()
    let root: URL
    private let removeFile: (@Sendable (URL) throws -> Void)?
    private static let changed = DocumentIssue(
        "副本已更改或含未登记的内容，已停止操作。请重新载入后检查。",
        "Copies changed or contain unlisted items. The operation stopped. Reload and check the files.")

    init(root: URL = DocumentDisk.root,
         removeFile: (@Sendable (URL) throws -> Void)? = nil) {
        self.root = root
        self.removeFile = removeFile
    }

    private func location(inTrash: Bool) throws -> URL {
        if let type = try LibraryStorage.type(at: root), type != .typeDirectory { throw DocumentIssue.invalid }
        guard inTrash else { return root }
        let trash = root.appending(path: ".trash")
        if let type = try LibraryStorage.type(at: trash), type != .typeDirectory { throw DocumentIssue.invalid }
        return trash
    }

    private func read(_ id: UUID, inTrash: Bool = false) throws -> DocumentRecord {
        guard let record = try load(id, in: location(inTrash: inTrash)) else { throw DocumentIssue.invalid }
        return record
    }

    // A clear preflight must be read-only, including for interrupted transfers.
    private func decode(_ id: UUID, in root: URL) throws -> DocumentRecord {
        let folder = root.appending(path: id.uuidString)
        let manifest = folder.appending(path: ".record")
        guard try LibraryStorage.type(at: folder) == .typeDirectory,
              let version = try LibraryStorage.version(at: manifest)
        else { throw DocumentIssue.invalid }
        var item = try JSONDecoder().decode(DocumentRecord.self, from: Data(contentsOf: manifest))
        guard try LibraryStorage.version(at: manifest) == version, item.id == id,
              !item.names.isEmpty, item.names.allSatisfy(LibraryFile.validName),
              Set(item.names).count == item.names.count else { throw DocumentIssue.invalid }
        if let name = item.pendingRemoval, !item.names.contains(name) { throw DocumentIssue.invalid }
        item.root = root
        return item
    }

    private func load(_ id: UUID, in root: URL) throws -> DocumentRecord? {
        var item = try decode(id, in: root)
        if let name = item.pendingRemoval {
            let observed = try checkContents(item, allowMissing: true)
            // A restart never repeats a deletion. If the file survived, roll back
            // the intent. Only a confirmed absence commits the manifest change.
            let present = try containsFile(name, in: item)
            guard present == (observed.files[name] != nil) else { throw Self.changed }
            if present {
                item.pendingRemoval = nil
                try write(item, in: item.folder)
            } else {
                return try finishRemoval(name, in: item, directory: observed.identity)
            }
        }
        return item
    }

    func records() throws -> [DocumentRecord] {
        try inventory().records
    }

    func inventory(inTrash: Bool = false) throws -> (records: [DocumentRecord], unreadable: Int) {
        let directory = try location(inTrash: inTrash)
        if inTrash {
            guard try LibraryStorage.type(at: directory) != nil else { return ([], 0) }
        } else {
            _ = try DocumentDisk.directory(directory)
        }
        let folders = try DocumentDisk.fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var items = [DocumentRecord]()
        var unreadable = 0
        for folder in folders {
            try Task.checkCancellation()
            guard let id = UUID(uuidString: folder.lastPathComponent), folder.lastPathComponent == id.uuidString
            else {
                if inTrash { unreadable += 1 }
                continue
            }
            do {
                if var item = try load(id, in: directory) {
                    // Legacy extras block destructive actions, but should not
                    // hide readable copies. Never expose a listed link as a row.
                    item.observed = try LibraryStorage.snapshot(item.names, in: item.folder, allowMissing: true)
                    if item.observed == nil {
                        for name in item.names {
                            try Task.checkCancellation()
                            _ = try containsFile(name, in: item)
                        }
                    }
                    items.append(item)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { unreadable += 1 }
        }
        // A restored sibling shares the original save date with its batch.
        return (items.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }, unreadable)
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
        _ = try DocumentDisk.directory(location(inTrash: false))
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
        record.observed = try LibraryStorage.snapshot(record.names, in: tmp)
        guard record.observed != nil else { throw DocumentIssue.write }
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
        // A tag editor can outlive a same-name replacement. Check the selected
        // copy alone so unrelated sibling removals and label edits remain valid.
        if let observed = id.observed {
            let file = batch.folder.appendingPathComponent(id.name, isDirectory: false)
            guard try observed.matches(file) else { throw Self.changed }
        }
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

    func clearRecent(confirmed expected: Clearance? = nil,
                     afterWrite: @Sendable () throws -> Void = {}) throws {
        // Preflight both locations before the first write. Do not reconcile a
        // pending move here: clear both labels and let normal reads recover it.
        let (checked, records) = try inspectLibrary(includingSignatures: false)
        guard expected == nil || checked == expected else { throw Self.changed }
        for var batch in records {
            try Task.checkCancellation()
            guard var labels = batch.labels, labels.values.contains(where: { $0.lastOpened != nil }) else { continue }
            for key in labels.keys { labels[key]?.lastOpened = nil }
            labels = labels.filter { $0.value != LibraryLabels() }
            batch.labels = labels.isEmpty ? nil : labels
            guard try checkContents(batch, allowMissing: true) == checked[batch.folder] else { throw Self.changed }
            try write(batch, in: batch.folder)
            try afterWrite()
        }
    }

    private func historyFile() throws -> URL? {
        let file = try location(inTrash: false).appending(path: ".searches")
        guard try LibraryStorage.type(at: file) != nil else { return nil }
        guard try LibraryStorage.version(at: file) != nil else { throw DocumentIssue.invalid }
        return file
    }

    func history() throws -> LibrarySearchHistory {
        guard let file = try historyFile() else { return LibrarySearchHistory() }
        guard try file.bytes() <= 64 * 1024 else { throw DocumentIssue.invalid }
        let saved = try JSONDecoder().decode(LibrarySearchHistory.self, from: Data(contentsOf: file))
        guard saved.isValid else { throw DocumentIssue.invalid }
        return saved
    }

    enum HistoryEdit { case submit(String), remove(String), clear }

    func historyConfirmation() throws -> LibraryStorage.Copy {
        guard let file = try historyFile(), let directory = try LibraryStorage.directory(at: root),
              let version = try LibraryStorage.version(at: file) else { throw Self.changed }
        return LibraryStorage.Copy(directory: directory, file: version)
    }

    @discardableResult
    func changeHistory(_ edit: HistoryEdit, confirmed expected: LibraryStorage.Copy? = nil) throws -> LibrarySearchHistory {
        if case .clear = edit {
            if let file = try historyFile() {
                let current = try historyConfirmation()
                guard expected == nil || current == expected, let version = current.file else { throw Self.changed }
                try Task.checkCancellation()
                try LibraryStorage.unlinkFile(file, in: current.directory, matching: version)
            } else if expected != nil { throw Self.changed }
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
        let file = try DocumentDisk.directory(root).appending(path: ".searches")
        try JSONEncoder().encode(state).write(to: file, options: [.atomic, .completeFileProtection])
        return state
    }

    private func containsFile(_ name: String, in record: DocumentRecord) throws -> Bool {
        let file = record.folder.appendingPathComponent(name, isDirectory: false)
        guard try LibraryStorage.type(at: file) != nil else { return false }
        guard try LibraryStorage.version(at: file) != nil else { throw DocumentIssue.invalid }
        return true
    }

    private func checkContents(_ record: DocumentRecord, allowMissing: Bool = false) throws -> LibraryStorage.Folder {
        guard try location(inTrash: record.root != root) == record.root,
              let contents = try LibraryStorage.snapshot(record.names, in: record.folder, allowMissing: allowMissing)
        else { throw Self.changed }
        return contents
    }

    private func finishRemoval(_ name: String, in current: DocumentRecord,
                               directory: LibraryStorage.Identity) throws -> DocumentRecord? {
        let checked = try checkContents(current, allowMissing: true)
        guard checked.identity == directory, checked.files[name] == nil else { throw Self.changed }
        var remaining = current
        remaining.pendingRemoval = nil
        remaining.names.removeAll { $0 == name }
        remaining.labels?[name] = nil
        if remaining.labels?.isEmpty == true { remaining.labels = nil }
        if remaining.names.isEmpty {
            try eraseFolder(current.folder, checked: checked)
            return nil
        }
        try write(remaining, in: current.folder)
        return remaining
    }

    private func confirmed(_ id: LibraryFile.ID, saved: Date?, allowMissing: Bool) throws -> DocumentRecord {
        var current = try decode(id.batch, in: location(inTrash: false))
        guard current.pendingRemoval == nil, current.names.contains(id.name),
              saved == nil || saved == current.date else { throw Self.changed }
        let checked = try checkContents(current, allowMissing: allowMissing)
        guard checked.copy(id.name) == id.observed else { throw Self.changed }
        current.observed = checked
        return current
    }

    func remove(_ id: LibraryFile.ID, saved: Date? = nil) throws {
        var current = try confirmed(id, saved: saved, allowMissing: true)
        guard let copy = id.observed else { throw Self.changed }
        try Task.checkCancellation()
        current.pendingRemoval = id.name
        try write(current, in: current.folder)
        // Removing the file is the commit point. Both sides of it are recoverable
        // on the next read, even if the final atomic manifest write fails.
        if let version = copy.file {
            let url = current.folder.appendingPathComponent(id.name, isDirectory: false)
            try Task.checkCancellation()
            if let removeFile { try removeFile(url) }
            else { try LibraryStorage.unlinkFile(url, in: copy.directory, matching: version) }
        }
        _ = try finishRemoval(id.name, in: current, directory: copy.directory)
    }

    private func confirmed(_ record: DocumentRecord, inTrash: Bool) throws -> DocumentRecord {
        var current = try decode(record.id, in: location(inTrash: inTrash))
        guard current.pendingRemoval == nil, current.root == record.root,
              current.date == record.date, current.names == record.names,
              current.operation == record.operation, let observed = record.observed else { throw Self.changed }
        current.observed = observed
        return current
    }

    func remove(_ record: DocumentRecord, inTrash: Bool = false) throws {
        let current = try confirmed(record, inTrash: inTrash)
        let checked = try checkContents(current, allowMissing: true)
        guard current.observed?.sameCopies(as: checked) == true else { throw Self.changed }
        try eraseFolder(current.folder, checked: checked)
    }

    private func moveBatch(_ current: DocumentRecord, to directory: URL) throws {
        let checked = try checkContents(current)
        guard current.observed?.sameCopies(as: checked) == true else { throw Self.changed }
        try Task.checkCancellation()
        if directory != root { _ = try DocumentDisk.directory(location(inTrash: true)) }
        let target = directory.appending(path: current.id.uuidString)
        guard try LibraryStorage.type(at: target) == nil else {
            throw DocumentIssue("目标位置已有同一批次，未覆盖任何文件。",
                                "This batch already exists at the destination. No files were replaced.")
        }
        try Task.checkCancellation()
        try DocumentDisk.fm.moveItem(at: current.folder, to: target)
    }

    func restore(_ record: DocumentRecord) throws {
        try moveBatch(confirmed(record, inTrash: true), to: root)
    }

    func moveToTrash(_ record: DocumentRecord) throws {
        let current = try confirmed(record, inTrash: false)
        try moveBatch(current, to: location(inTrash: true))
    }

    enum TrashCheckpoint { case prepared, moved }

    func moveToTrash(_ file: LibraryFile, checkpoint: @Sendable (TrashCheckpoint) throws -> Void = { _ in }) throws {
        let name = file.id.name
        var current = try confirmed(file.id, saved: file.saved, allowMissing: false)
        if current.names.count == 1 {
            try moveBatch(current, to: location(inTrash: true))
            return
        }

        // Split one sibling into its own batch. Two existing pendingRemoval
        // markers bracket a single same-volume move. After an interruption the
        // side with the file keeps its labels, the other drops the empty entry.
        try Task.checkCancellation()
        let trash = try DocumentDisk.directory(location(inTrash: true))
        let labels = current.labels?[name].map { [name: $0] }
        var removed = DocumentRecord(date: current.date, operation: current.operation, names: [name],
                                     labels: labels, pendingRemoval: name, root: trash)
        let stage = try DocumentDisk.job()
        defer { DocumentDisk.clean(stage) }
        try write(removed, in: stage)
        try Task.checkCancellation()
        try DocumentDisk.fm.moveItem(at: stage, to: removed.folder)
        current.pendingRemoval = name
        try write(current, in: current.folder)
        let source = try checkContents(current)
        let target = try checkContents(removed, allowMissing: true)
        guard source.copy(name) == file.id.observed, target.files[name] == nil else { throw Self.changed }
        try checkpoint(.prepared)
        try Task.checkCancellation()
        guard try checkContents(current) == source, try checkContents(removed, allowMissing: true) == target
        else { throw Self.changed }
        try DocumentDisk.fm.moveItem(at: current.folder.appendingPathComponent(name),
                                     to: removed.folder.appendingPathComponent(name))
        try checkpoint(.moved)
        do {
            let moved = try checkContents(removed)
            guard moved.identity == target.identity, moved.files[name]?.identity == source.files[name]?.identity,
                  moved.files[".record"] == target.files[".record"] else { throw Self.changed }
            _ = try finishRemoval(name, in: current, directory: source.identity)
            removed.pendingRemoval = nil
            try write(removed, in: removed.folder)
        } catch {
            throw DocumentIssue("副本已移到回收站，但记录尚未更新完成。请检查可用空间后重新打开本地副本和回收站。",
                                "The copy moved to Trash, but its records are pending. Check free space and reopen Local Copies and Trash.")
        }
    }

    typealias Clearance = [URL: LibraryStorage.Folder]

    // Normal browsing skips unrelated entries. A destructive operation must
    // account for every child, including hidden files and unreadable batches.
    private func inspectLibrary(includingSignatures: Bool) throws -> (Clearance, [DocumentRecord]) {
        var checked = Clearance()
        var records = [DocumentRecord]()
        for inTrash in [false, true] {
            try Task.checkCancellation()
            let parent = try location(inTrash: inTrash)
            guard let directory = try LibraryStorage.directory(at: parent) else { continue }
            var files = [String: LibraryStorage.Version]()
            for name in try DocumentDisk.fm.contentsOfDirectory(atPath: parent.path) {
                try Task.checkCancellation()
                if !inTrash && name == ".trash" {
                    guard try LibraryStorage.directory(at: parent.appending(path: name)) != nil else { throw Self.changed }
                } else if !inTrash && name == ".searches" {
                    guard let file = try LibraryStorage.version(at: parent.appending(path: name)) else { throw Self.changed }
                    files[name] = file
                } else {
                    guard let id = UUID(uuidString: name), id.uuidString == name,
                          let batch = try? decode(id, in: parent) else { throw Self.changed }
                    checked[batch.folder] = try checkContents(batch, allowMissing: true)
                    records.append(batch)
                }
            }
            checked[parent] = LibraryStorage.Folder(identity: directory, files: files)
        }
        if includingSignatures && root == DocumentDisk.root {
            let folder = SignatureStore.local.folder
            if try LibraryStorage.type(at: folder) != nil {
                guard let directory = try LibraryStorage.directory(at: folder) else { throw Self.changed }
                var files = [String: LibraryStorage.Version]()
                for name in try DocumentDisk.fm.contentsOfDirectory(atPath: folder.path) {
                    try Task.checkCancellation()
                    guard let id = UUID(uuidString: String(name.dropLast(4))), name == id.uuidString + ".png",
                          let file = try LibraryStorage.version(at: folder.appending(path: name)) else { throw Self.changed }
                    files[name] = file
                }
                checked[folder] = LibraryStorage.Folder(identity: directory, files: files)
            }
        }
        return (checked, records)
    }

    func clearance(includingSignatures: Bool) throws -> Clearance {
        try inspectLibrary(includingSignatures: includingSignatures).0
    }

    private func eraseFolder(_ folder: URL, checked: LibraryStorage.Folder) throws {
        try Task.checkCancellation()
        guard try LibraryStorage.directory(at: folder) == checked.identity else { throw Self.changed }
        for (name, version) in checked.files where name != ".record" {
            try Task.checkCancellation()
            try LibraryStorage.unlinkFile(folder.appendingPathComponent(name, isDirectory: false),
                                          in: checked.identity, matching: version)
        }
        // Leave the manifest in place on cancellation or unexpected additions.
        if let manifest = checked.files[".record"] {
            guard try DocumentDisk.fm.contentsOfDirectory(atPath: folder.path) == [".record"] else { throw Self.changed }
            try LibraryStorage.unlinkFile(folder.appending(path: ".record"), in: checked.identity, matching: manifest)
        }
        try LibraryStorage.removeEmpty(folder, matching: checked.identity)
    }

    func clear(confirmed expected: Clearance? = nil) throws {
        let checked = try clearance(includingSignatures: true)
        guard expected == nil || checked == expected else { throw Self.changed }
        // Remove verified children before their containers. Never sweep a tree.
        for (folder, contents) in checked.sorted(by: { $0.key.pathComponents.count > $1.key.pathComponents.count }) {
            try eraseFolder(folder, checked: contents)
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
    private(set) var historyIssue: String?
    private var historyID = UUID()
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
        case file(LibraryFile), batch(DocumentRecord)
        case all(Repository.Clearance), recent(Repository.Clearance)

        var canMoveToTrash: Bool {
            switch self {
            case .file, .batch: return true
            case .all, .recent: return false
            }
        }

        var title: String {
            switch self {
            case .file(let file):
                return tr("删除“\(file.id.name)”这一份本地副本？", "Delete the local copy “\(file.id.name)”?")
            case .batch(let batch):
                return tr("删除本批全部 \(batch.names.count) 份副本？", "Delete all \(batch.names.count) copies in this batch?")
            case .all:
                return tr("清除全部本地副本（含回收站）、处理记录、搜索记录和常用签名？此操作无法撤销。",
                          "Permanently clear all local copies including Trash, processing and search history, and saved signatures?")
            case .recent:
                return tr("清空最近打开的记录（含回收站）？所有文件、收藏和标签都会保留。",
                          "Clear recent activity, including Trash? Files, favorites and tags will be kept.")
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
            // A replacement can invalidate a search hit or duplicate group even
            // when the stable row ID and the manifest did not change.
            if !files.elementsEqual(entries, by: { $0.id == $1.id && $0.id.observed == $1.id.observed }) {
                fileRevision += 1
            }
            if !files.elementsEqual(entries, by: { $0.labels.tags == $1.labels.tags }) { tagRevision += 1 }
            records = items
            batches = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            files = entries
            byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
            tags = LibraryLabels.unique(files.flatMap { $0.labels.tags }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            await refreshHistory()
        } catch is CancellationError { return }
        catch { if loadID == token { self.error = error.localizedDescription } }
    }

    func changeHistory(_ edit: Repository.HistoryEdit, confirmed: LibraryStorage.Copy? = nil) {
        Task { await refreshHistory(edit, confirmed: confirmed) }
    }

    func refreshHistory(_ edit: Repository.HistoryEdit? = nil, confirmed: LibraryStorage.Copy? = nil) async {
        let token = UUID()
        historyID = token
        do {
            let saved: LibrarySearchHistory
            if let edit { saved = try await Repository.shared.changeHistory(edit, confirmed: confirmed) }
            else { saved = try await Repository.shared.history() }
            guard historyID == token else { return }
            history = saved
            historyIssue = nil
        } catch {
            guard historyID == token else { return }
            history = LibrarySearchHistory()
            historyIssue = tr("无法读取或更改搜索历史。请解锁设备、检查可用空间后重试。",
                              "Could not read or update search history. Unlock your device, check free space and retry.")
            if case .submit? = edit { self.error = historyIssue }
        }
    }

    func change(_ id: LibraryFile.ID, _ edit: Repository.Edit) {
        perform { try await $0.update(id, edit) }
    }

    func clearRecent(confirmed: Repository.Clearance? = nil) {
        perform { try await $0.clearRecent(confirmed: confirmed) }
    }

    func erase(_ target: Removal, permanently: Bool) {
        perform { store in
            switch target {
            case .file(let file):
                if permanently { try await store.remove(file.id, saved: file.saved) }
                else { try await store.moveToTrash(file) }
            case .batch(let batch):
                if permanently { try await store.remove(batch) }
                else { try await store.moveToTrash(batch) }
            case .all(let checked):
                if permanently { try await store.clear(confirmed: checked) }
            case .recent(let checked):
                if permanently { try await store.clearRecent(confirmed: checked) }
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
