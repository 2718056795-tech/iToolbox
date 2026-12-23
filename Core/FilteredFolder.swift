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

    // Called off the main thread. Never open a file or walk a subdirectory here.
    func files(matching format: ImportFormat) throws -> [URL] {
        try Task.checkCancellation()
        let manager = FileManager.default
        guard url.isFileURL, try manager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isDirectoryKey, .isHiddenKey, .isSymbolicLinkKey,
            .isPackageKey, .isAliasFileKey, .isUbiquitousItemKey
        ]
        let children = try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys),
                                                       options: [.skipsHiddenFiles])
        var matches = [URL]()
        for child in children {
            try Task.checkCancellation()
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
                    guard info?.isUbiquitousItem == true, info?.isDirectory == false,
                          info?.isSymbolicLink == false else { continue }
                }
            }
            matches.append(child)
        }
        try Task.checkCancellation()
        return matches.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
