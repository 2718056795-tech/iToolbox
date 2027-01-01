import Foundation
import UIKit

struct SignatureStore {
    let folder: URL
    static let local = SignatureStore(folder: URL.applicationSupportDirectory.appending(path: "Signatures"))

    func list() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func read(_ file: URL) throws -> Data {
        guard file.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path,
            file.pathExtension == "png"
        else { throw DocumentIssue.invalid }
        let bytes = try Data(contentsOf: file)
        guard UIImage(data: bytes) != nil else { throw DocumentIssue.invalid }
        return bytes
    }
    func save(_ data: Data) throws {
        guard UIImage(data: data) != nil else { throw DocumentIssue.invalid }
        let file = try DocumentDisk.directory(folder).appending(path: UUID().uuidString + ".png")
        try data.write(to: file, options: [.withoutOverwriting, .completeFileProtection])
        do {
            guard try read(file) == data else { throw DocumentIssue.write }
        } catch {
            DocumentDisk.clean(file)
            throw error
        }
    }

    struct Removal {
        fileprivate let name: String
        fileprivate let directory: LibraryStorage.Identity
        fileprivate let version: LibraryStorage.Version
    }

    func prepareRemoval(_ file: URL) throws -> Removal {
        guard let directory = try LibraryStorage.directory(at: folder),
              let listed = try list().first(where: { $0 == file }),
              let version = try LibraryStorage.version(at: listed),
              try LibraryStorage.directory(at: folder) == directory
        else { throw DocumentIssue.invalid }
        return Removal(name: listed.lastPathComponent, directory: directory, version: version)
    }

    func confirmRemoval(_ removal: Removal) throws {
        // Check only this entry. Another signature may have been saved while the alert was open.
        let file = folder.appendingPathComponent(removal.name, isDirectory: false)
        do {
            try LibraryStorage.unlinkFile(file, in: removal.directory, matching: removal.version)
        } catch {
            throw DocumentIssue("无法核对或移除这份常用签名。请重新检查签名库。",
                                "Couldn’t verify or remove this saved signature. Check your saved signatures again.")
        }
    }

    func remove(_ file: URL) throws {
        try confirmRemoval(prepareRemoval(file))
    }
}
