#if STANDALONE || targetEnvironment(simulator)
import Foundation
import ZIPFoundation
#if canImport(Darwin)
import Darwin
#endif

/// Only the extension's immutable, fully staged Inbox-UUID directories are deliveries.
/// A confirmation applies to the actual files shown, never to a replacement at the same path.
private struct InboxSnapshot: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let name: String
        let inode: UInt64
        let size: UInt64
        let modified: Date
        let regular: Bool
    }

    let id: UUID
    let directory: UInt64
    let created: Date?
    let entries: [Entry]

    init(_ id: UUID, at folder: URL) throws {
        let fm = DocumentDisk.fm
        let attributes = try fm.attributesOfItem(atPath: folder.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let number = attributes[.systemFileNumber] as? NSNumber else { throw DocumentIssue.invalid }
        self.id = id
        directory = number.uint64Value
        created = attributes[.creationDate] as? Date
        entries = try fm.contentsOfDirectory(atPath: folder.path).sorted().map { name in
            let file = folder.appendingPathComponent(name)
            let info = try fm.attributesOfItem(atPath: file.path)
            guard let kind = info[.type] as? FileAttributeType,
                  kind == .typeRegular || kind == .typeSymbolicLink,
                  let inode = info[.systemFileNumber] as? NSNumber,
                  let bytes = info[.size] as? NSNumber, let modified = info[.modificationDate] as? Date
            else { throw DocumentIssue.invalid }
            return Entry(name: name, inode: inode.uint64Value, size: bytes.uint64Value,
                         modified: modified, regular: kind == .typeRegular)
        }
    }

    func inputs(in folder: URL) throws -> [URL] {
        guard (1...50).contains(entries.count) else { throw DocumentIssue.invalid }
        return try entries.map { entry in
            try Task.checkCancellation()
            let file = folder.appendingPathComponent(entry.name)
            guard entry.regular, entry.size > 0, LibraryFile.validName(entry.name) else { throw DocumentIssue.invalid }
            if file.pathExtension.lowercased() == "zip" {
                // Check the container only. Receiving a copy never extracts entries.
                _ = try Archive(url: file, accessMode: .read)
            } else if !file.isPDF && !file.isPhoto {
                throw DocumentIssue.invalid
            }
            return file
        }
    }

    func removeCopies(in folder: URL) throws {
        guard try InboxSnapshot(id, at: folder) == self else { throw DocumentIssue.invalid }
        // Never recursively delete an inbox. Unlink handles a symlink itself,
        // and rmdir fails safely if an unexpected child arrived during cleanup.
        for entry in entries {
            try Task.checkCancellation()
            let file = folder.appending(path: entry.name)
            guard unlink(file.path) == 0 else { throw DocumentIssue.write }
        }
        guard rmdir(folder.path) == 0 else { throw DocumentIssue.write }
    }
}

struct InboxProblem: Identifiable, Sendable {
    let id: UUID
    let message: String
    fileprivate let pending: InboxSnapshot?
    var canDiscard: Bool { pending != nil }
    var title: String {
        let shortID = String(id.uuidString.prefix(8))
        return tr("分享批次 \(shortID)", "Shared batch \(shortID)")
    }
    var detail: String? {
        guard let pending else { return nil }
        let entries = pending.entries
        let names = entries.prefix(3).map(\.name).joined(separator: ", ")
        let date = pending.created.map { $0.formatted(date: .abbreviated, time: .standard) + " · " } ?? ""
        return date + tr("\(entries.count) 个文件", "\(entries.count) files") + (names.isEmpty ? "" : " · " + names)
    }
}

extension Repository {
    #if STANDALONE
    func receive(discarding problem: InboxProblem? = nil) throws -> [InboxProblem] {
        var candidates = [String]()
        if let configured = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String,
           !configured.isEmpty {
            candidates.append(configured)
        }
        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            let derived = "group." + bundleID
            if !candidates.contains(derived) { candidates.append(derived) }
        }
        guard let group = candidates.compactMap({
            DocumentDisk.fm.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }).first else {
            return []
        }
        return try receive(in: group, discarding: problem)
    }
    #endif

    enum InboxCheckpoint { case prepared, published, discarded, cleaned }

    /// An actor turn owns the entire handoff. There are no suspension points between
    /// checking a receipt, committing its payload and retiring the shared copies.
    func receive(in group: URL, discarding problem: InboxProblem? = nil,
                 checkpoint: @Sendable (InboxCheckpoint, UUID) throws -> Void = { _, _ in }) throws -> [InboxProblem] {
        let fm = DocumentDisk.fm
        let folders = Set(try fm.contentsOfDirectory(atPath: group.path))
        let receipts = root.deletingLastPathComponent().appending(path: ".\(root.lastPathComponent)-inbox")
        // Also finish an interrupted removal of the receipt itself. Only a
        // committed ticket without a payload can be retired without a source.
        var tickets = [String]()
        if fm.fileExists(atPath: receipts.path) {
            let info = try fm.attributesOfItem(atPath: receipts.path)
            guard info[.type] as? FileAttributeType == .typeDirectory else { throw DocumentIssue.invalid }
            tickets = try fm.contentsOfDirectory(atPath: receipts.path)
        }
        let deliveries = folders.union(tickets.map { "Inbox-" + $0 }).sorted()
        var problems = [InboxProblem]()
        for name in deliveries where name.hasPrefix("Inbox-") {
            guard let id = UUID(uuidString: String(name.dropFirst(6))), name == "Inbox-" + id.uuidString else { continue }
            if let problem, problem.id != id { continue }
            try Task.checkCancellation()
            let folder = group.appending(path: name)
            let ticket = receipts.appending(path: id.uuidString)
            var pending: InboxSnapshot?
            var cleanup = false
            do {
                let current = try folders.contains(name) ? InboxSnapshot(id, at: folder) : nil
                let processed = try hasReceipt(at: ticket, id: id, matching: current)
                if !processed {
                    guard let current else { throw DocumentIssue.invalid }
                    if let problem, problem.pending != current { throw DocumentIssue.invalid }
                    pending = current
                    try deliver(current, from: folder, ticket: ticket, discard: problem != nil, checkpoint: checkpoint)
                }
                cleanup = true
                pending = nil
                if !processed { try checkpoint(problem == nil ? .published : .discarded, id) }
                try Task.checkCancellation()
                if let current {
                    try current.removeCopies(in: folder)
                    try checkpoint(.cleaned, id)
                }
                try fm.removeItem(at: ticket)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let message: String
                if cleanup {
                    message = tr("已处理，待清理分享临时副本。重试不会再次导入。",
                                 "Processed. Retry to clean up shared copies without importing again.")
                } else if pending == nil {
                    message = tr("批次或接收记录不可读或已更改。已停止处理，请解锁设备后重试。",
                                 "The batch or receipt changed or could not be read. Unlock and retry.")
                } else {
                    message = tr("本批未导入。请检查是否有空文件、加密 PDF、损坏文件或空间不足。",
                                 "Batch not imported. Check for empty files, locked PDFs, damage or low storage.")
                }
                problems.append(InboxProblem(id: id, message: message, pending: pending))
            }
        }
        return problems
    }

    /// A ticket is installed atomically with its verified payload *inside* it.
    /// The single move to the library both publishes the record and removes
    /// the payload from its ticket. The receipt survives edits, deletion and
    /// clearing the library until the shared copies have actually gone away.
    private func deliver(_ batch: InboxSnapshot, from folder: URL, ticket: URL, discard: Bool,
                         checkpoint: (InboxCheckpoint, UUID) throws -> Void) throws {
        let fm = DocumentDisk.fm
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let prepared = try DocumentDisk.directory(job.appending(path: "delivery"))
        let destination = root.appending(path: batch.id.uuidString)
        if !discard {
            let inputs = try batch.inputs(in: folder)
            let payload = try DocumentDisk.directory(prepared.appending(path: "payload"))
            _ = try prepareBatch(inputs, in: payload, name: nil, operation: DocumentTool.store.rawValue, id: batch.id)
        }
        try JSONEncoder().encode(batch).write(to: prepared.appending(path: "receipt"), options: .completeFileProtection)
        _ = try DocumentDisk.directory(ticket.deletingLastPathComponent())
        try Task.checkCancellation()
        guard try InboxSnapshot(batch.id, at: folder) == batch else { throw DocumentIssue.invalid }
        try fm.moveItem(at: prepared, to: ticket)
        // Explicit discard installs a receipt without a payload. A partial
        // deletion must never turn into a smaller import on the next launch.
        if discard { return }
        try checkpoint(.prepared, batch.id)
        do {
            try Task.checkCancellation()
            try fm.moveItem(at: ticket.appending(path: "payload"), to: destination)
        } catch {
            // Retire the entire uncommitted ticket, never just its payload.
            try fm.moveItem(at: ticket, to: prepared)
            throw error
        }
    }

    private func hasReceipt(at ticket: URL, id: UUID, matching current: InboxSnapshot?) throws -> Bool {
        let fm = DocumentDisk.fm
        let info: [FileAttributeKey: Any]
        do { info = try fm.attributesOfItem(atPath: ticket.path) }
        catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return false
        }
        guard info[.type] as? FileAttributeType == .typeDirectory else { throw DocumentIssue.invalid }
        let contents = Set(try fm.contentsOfDirectory(atPath: ticket.path))
        if current == nil && contents.isEmpty { return true }
        let file = ticket.appending(path: "receipt")
        _ = try file.bytes()
        let saved = try JSONDecoder().decode(InboxSnapshot.self, from: Data(contentsOf: file))
        guard saved.id == id else { throw DocumentIssue.invalid }
        if contents == ["receipt", "payload"] {
            // Crash before the commit. Keep the original inbox untouched and
            // redo validation. A crash while rolling back must also be safe.
            guard current == saved else { throw DocumentIssue.invalid }
            let job = try DocumentDisk.job()
            defer { DocumentDisk.clean(job) }
            try fm.moveItem(at: ticket, to: job.appending(path: "uncommitted"))
            return false
        }
        // Interrupted cleanup can leave a strict subset, never a replacement
        // file or a new child. Preserve unexpected changes for investigation.
        guard contents == ["receipt"] else { throw DocumentIssue.invalid }
        if let current {
            // Removing children can change directory timestamps.
            guard current.directory == saved.directory,
                  current.entries.allSatisfy(saved.entries.contains) else { throw DocumentIssue.invalid }
        }
        return true
    }
}
#endif
