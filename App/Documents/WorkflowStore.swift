import Foundation

/// Only a successful read gives this shelf permission to replace its snapshot.
/// Keep the exact bytes so an older editor cannot overwrite a newer file.
struct WorkflowStore {
    // Two shelves can hold the same snapshot. Serialize the comparison and
    // replacement together, including the first creation, within this process.
    private static let writer = NSLock()
    let file: URL
    private(set) var recipes = [Recipe]()
    private(set) var issue: String?
    private var snapshot: Data?
    private(set) var canWrite = false

    init(file: URL) { self.file = file }

    struct RunCheck: Identifiable, Sendable {
        let id = UUID()
        let recipeID: UUID
        fileprivate let file: URL
        fileprivate let snapshot: Data

        func matchesDisk() async -> Bool {
            await WorkflowStore.reader.matches(self)
        }
    }

    // Reading a saved recipe can touch a protected file. Keep that off the
    // main actor and check the exact version shown when the user tapped Run.
    private actor Reader {
        func matches(_ check: RunCheck) -> Bool {
            do {
                return try WorkflowStore.writer.withLock {
                    try WorkflowStore.contents(of: check.file) == check.snapshot
                }
            } catch { return false }
        }
    }
    private static let reader = Reader()

    func checkBeforeRunning(_ id: UUID) -> RunCheck? {
        guard canWrite, let snapshot, let recipe = recipes.first(where: { $0.id == id }),
              recipe.failure == nil else { return nil }
        return RunCheck(recipeID: id, file: file, snapshot: snapshot)
    }

    mutating func checkedRecipe(_ check: RunCheck, matches: Bool) -> Recipe? {
        // A late reply cannot start an old recipe or block an already refreshed shelf.
        guard canWrite, file == check.file, snapshot == check.snapshot else { return nil }
        guard matches else {
            canWrite = false
            issue = tr("工作流已更改或无法读取。请重新加载，核对步骤后再运行。",
                       "Workflows changed or could not be read. Reload and review the steps before running.")
            return nil
        }
        return recipes.first { $0.id == check.recipeID && $0.failure == nil }
    }

    private static func contents(of file: URL) throws -> Data? {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw DocumentIssue.invalid }
        return try Data(contentsOf: file)
    }

    mutating func reload() {
        canWrite = false
        snapshot = nil
        do {
            let data = try Self.contents(of: file)
            let list = try data.map { try JSONDecoder().decode([Recipe].self, from: $0) } ?? []
            guard Set(list.map(\.id)).count == list.count,
                  list.allSatisfy({ Set($0.steps.map(\.id)).count == $0.steps.count }) else {
                throw DocumentIssue.invalid
            }
            recipes = list
            snapshot = data
            issue = nil
            canWrite = true
        } catch {
            issue = tr("无法读取已保存的工作流，已暂停写入并保留原文件。请解锁设备或确认应用版本后重试。",
                       "Saved workflows could not be read. The file is unchanged and editing is disabled. Unlock your device or check the app version, then retry.")
        }
    }

    mutating func save(_ recipe: Recipe) throws {
        if let failure = recipe.failure { throw DocumentIssue(failure, failure) }
        var next = recipes
        if let index = next.firstIndex(where: { $0.id == recipe.id }) {
            next[index] = recipe
        } else {
            next.append(recipe)
        }
        try persist(next)
    }

    /// Explicit conflict recovery. A failed read or write must not re-enable
    /// the stale editor or let its next Save overwrite the newer recipe.
    mutating func saveCopyAfterReload(_ draft: Recipe) throws {
        if let failure = draft.failure { throw DocumentIssue(failure, failure) }
        var latest = WorkflowStore(file: file)
        latest.reload()
        if let issue = latest.issue { throw DocumentIssue(issue, issue) }
        guard snapshot == nil || latest.snapshot != nil else {
            throw DocumentIssue("原工作流文件暂时找不到。请恢复文件后重试，草稿仍在。",
                                "The workflow file is missing. Restore it and retry. Your draft is still open.")
        }
        var copy = draft
        copy.id = UUID()
        let names = Set(latest.recipes.map(\.name))
        if names.contains(draft.name) {
            let base = draft.name + tr(" 副本", " Copy")
            copy.name = base
            var number = 2
            while names.contains(copy.name) {
                copy.name = "\(base) \(number)"
                number += 1
            }
        }
        try latest.save(copy)
        self = latest
    }

    mutating func remove(_ id: UUID) throws {
        try persist(recipes.filter { $0.id != id })
    }

    private mutating func persist(_ list: [Recipe]) throws {
        let blocked = DocumentIssue("工作流文件已更改或无法读取，未写入任何更改。",
                                    "The workflow file changed or cannot be read. Nothing was saved.")
        guard canWrite else { throw blocked }
        let data = try JSONEncoder().encode(list)
        Self.writer.lock()
        defer { Self.writer.unlock() }
        do {
            guard try Self.contents(of: file) == snapshot else { throw blocked }
        } catch {
            canWrite = false
            issue = blocked.localizedDescription
            throw blocked
        }
        let folder = try DocumentDisk.directory(file.deletingLastPathComponent())
        if snapshot == nil {
            // Move the complete first version into place only if the destination is still free.
            let temporary = folder.appending(path: UUID().uuidString)
            defer { DocumentDisk.clean(temporary) }
            try data.write(to: temporary, options: [.withoutOverwriting, .completeFileProtection])
            try FileManager.default.moveItem(at: temporary, to: file)
        } else {
            try data.write(to: file, options: [.atomic, .completeFileProtection])
        }
        snapshot = data
        recipes = list
    }
}
