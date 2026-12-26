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
    func remove(_ file: URL) throws {
        guard try list().contains(file) else { throw DocumentIssue.invalid }
        try FileManager.default.removeItem(at: file)
    }
}
