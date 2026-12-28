import Foundation

/// Capture the picker grant in its delegate. A local copy may need no grant.
final class FileAccess: Sendable {
    let url: URL
    #if canImport(Darwin)
    private let scoped: Bool
    #endif

    init(url: URL) {
        self.url = url
        #if canImport(Darwin)
        scoped = url.isFileURL && url.startAccessingSecurityScopedResource()
        #endif
    }

    deinit {
        #if canImport(Darwin)
        if scoped { url.stopAccessingSecurityScopedResource() }
        #endif
    }
}

/// A directory grant is shared by the browser and just the selected reads.
final class FilteredFolder: Identifiable, Sendable {
    let id = UUID()
    let access: FileAccess
    var url: URL { access.url }

    init(url: URL) { access = FileAccess(url: url) }

    /// One checkmark identifies the version the user selected. Keep no
    /// descriptor open while the list is being searched or rearranged.
    struct Choice: Sendable {
        let url: URL
        let snapshot: OpenedImport.Selection
    }

    // Run off the UI thread. A legacy zero-byte iCloud placeholder can
    // finish downloading between checking the row and pressing Import.
    func check(_ file: URL) async -> Choice {
        let snapshot = OpenedImport.Selection(at: file).checkingPlaceholder(at: file)
        return Choice(url: file, snapshot: snapshot)
    }

    // Called off the main thread. Never open a file or walk a subdirectory here.
    func files(matching format: ImportFormat, isCancelled: () -> Bool = { false }) throws -> [URL] {
        if isCancelled() || Task.isCancelled { throw CancellationError() }
        let manager = FileManager.default
        guard url.isFileURL, try manager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isDirectoryKey, .isHiddenKey, .isSymbolicLinkKey,
            .isPackageKey, .isAliasFileKey
        ]
        // Filter names first. Do not ask a file provider for download state,
        // aliases or package metadata of every unrelated item in a directory.
        let children = try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: [],
                                                       options: [.skipsHiddenFiles])
        var matches = [URL]()
        for child in children {
            if isCancelled() || Task.isCancelled { throw CancellationError() }
            guard !child.hasDirectoryPath, !child.lastPathComponent.hasPrefix("."),
                  format.accepts(child) else { continue }
            let info = try? child.resourceValues(forKeys: keys)
            guard info?.isHidden != true, info?.isDirectory != true, info?.isSymbolicLink != true,
                  info?.isAliasFile != true, info?.isPackage != true else { continue }
            if let regular = info?.isRegularFile {
                guard regular else { continue }
            } else {
                // Some providers omit isRegularFile. Fall back to file attributes,
                // without testing for locally downloaded contents or a positive size.
                let type = try? manager.attributesOfItem(atPath: child.path)[.type] as? FileAttributeType
                if let type {
                    guard type == .typeRegular else { continue }
                } else {
                    guard info?.isDirectory == false, info?.isSymbolicLink == false,
                          (try? child.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
                    else { continue }
                }
            }
            matches.append(child)
        }
        if isCancelled() || Task.isCancelled { throw CancellationError() }
        return matches.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
