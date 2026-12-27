import Foundation

/// Only a successful read gives this shelf permission to replace its snapshot.
/// Keep the exact bytes so an older editor cannot overwrite a newer file.
struct WorkflowStore {
    let file: URL
    private(set) var recipes = [Recipe]()
    private(set) var issue: String?
    private var snapshot: Data?
    private(set) var canWrite = false

    init(file: URL) { self.file = file }

    private func contents() throws -> Data? {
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
            let data = try contents()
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
        var next = recipes
        if let index = next.firstIndex(where: { $0.id == recipe.id }) {
            next[index] = recipe
        } else {
            next.append(recipe)
        }
        try persist(next)
    }

    mutating func remove(_ id: UUID) throws {
        try persist(recipes.filter { $0.id != id })
    }

    private mutating func persist(_ list: [Recipe]) throws {
        let blocked = DocumentIssue("工作流文件已更改或无法读取。未写入任何更改，请返回列表重新加载。",
                                    "The workflow file changed or cannot be read. Nothing was saved. Reload the list to continue.")
        guard canWrite else { throw blocked }
        let data = try JSONEncoder().encode(list)
        do {
            guard try contents() == snapshot else { throw blocked }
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
