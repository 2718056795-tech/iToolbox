import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// WhisperAssets serializes checks, installation and removal on the main actor.
/// The store accepts only the app's Application Support root, never an import URL.
struct WhisperStore {
    private let directory: URL
    var model: URL { directory.appendingPathComponent(WhisperModelFile.name) }
    var staging: URL { directory.appendingPathComponent(".installing", isDirectory: true) }

    init(applicationSupport: URL) throws {
        guard applicationSupport.isFileURL else { throw WhisperModelFile.Issue.storage }
        var folder = applicationSupport.appendingPathComponent("OfflineSpeech", isDirectory: true)
        let files = FileManager.default
        if !files.fileExists(atPath: folder.path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        guard Self.type(folder) == .typeDirectory else { throw WhisperModelFile.Issue.storage }
        #if os(iOS)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        #endif
        directory = folder
    }

    private static func type(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type]) as? FileAttributeType
    }

    // A corrupt model still occupies space. Validation is separate from deletion.
    var hasFile: Bool {
        Self.type(directory) == .typeDirectory && Self.type(model) == .typeRegular
    }

    func removeModel() throws {
        guard hasFile, unlink(model.path) == 0 else { throw WhisperModelFile.Issue.storage }
    }

    private static func isPrivateCopy(_ name: String) -> Bool {
        if name == WhisperModelFile.name { return true }
        guard name.hasSuffix(".bin") else { return false }
        let stem = String(name.dropLast(4))
        return UUID(uuidString: stem)?.uuidString == stem
    }

    // A process kill bypasses defer. Older builds used a fresh UUID directory
    // for each attempt. Touch only the exact single-file layouts we generated.
    func recoverInterruptedInstall() throws {
        guard Self.type(directory) == .typeDirectory else { throw WhisperModelFile.Issue.storage }
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path)
        where name == staging.lastPathComponent || UUID(uuidString: name)?.uuidString == name {
            try discard(directory.appendingPathComponent(name, isDirectory: true))
        }
    }

    private func discard(_ folder: URL) throws {
        guard Self.type(folder) == .typeDirectory else { return }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        if let name = names.first {
            let file = folder.appendingPathComponent(name)
            guard names.count == 1, Self.isPrivateCopy(name), Self.type(file) == .typeRegular else { return }
            guard unlink(file.path) == 0 else { throw WhisperModelFile.Issue.storage }
        }
        // Never recursively delete a folder, even if its contents changed.
        guard rmdir(folder.path) == 0 else { throw WhisperModelFile.Issue.storage }
    }

    func beginInstall() throws {
        try recoverInterruptedInstall()
        guard Self.type(staging) == nil else { throw WhisperModelFile.Issue.storage }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
    }

    func finishInstall() throws {
        guard Self.type(directory) == .typeDirectory else { throw WhisperModelFile.Issue.storage }
        try discard(staging)
    }

    /// Both paths are in the same private directory tree. Only call after the
    /// staged bytes pass the model's length and SHA-256 checks.
    func publishVerifiedCopy(_ input: URL) throws {
        guard Self.type(directory) == .typeDirectory, Self.type(staging) == .typeDirectory,
              input.isFileURL, input.deletingLastPathComponent().path == staging.path,
              Self.isPrivateCopy(input.lastPathComponent), Self.type(input) == .typeRegular,
              Self.type(model) == nil || hasFile,
              rename(input.path, model.path) == 0 else { throw WhisperModelFile.Issue.storage }
    }
}
