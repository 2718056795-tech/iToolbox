import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

enum LibraryDuplicates {
    struct Group: Identifiable, Sendable {
        let id: LibraryFile.ID
        let bytes: UInt64
        let files: [LibraryFile]
    }

    struct Report: Sendable {
        var groups = [Group]()
        var skipped = Set<LibraryFile.ID>()
    }

    private struct Snapshot {
        let file: LibraryFile
        let bytes: UInt64
        let modified: Date
        let number: UInt64

        init(_ file: LibraryFile) throws {
            guard file.url.isFileURL, try file.id.observed?.matches(file.url) != false else { throw Failure.changed }
            let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber,
                  let date = attributes[.modificationDate] as? Date,
                  let inode = attributes[.systemFileNumber] as? NSNumber else { throw Failure.changed }
            self.file = file
            bytes = size.uint64Value
            modified = date
            number = inode.uint64Value
        }

        func validate() throws {
            let current = try Snapshot(file)
            guard current.bytes == bytes, current.modified == modified, current.number == number else {
                throw Failure.changed
            }
        }
    }

    private enum Failure: Error { case changed }
    private static let chunkSize = 256 * 1024

    private static func check(_ progress: Progress?) throws {
        try Task.checkCancellation()
        if progress?.isCancelled == true { throw CancellationError() }
    }

    // The size and digest only select candidates. Byte comparison is always authoritative.
    static func scan(_ files: [LibraryFile], progress: Progress? = nil) throws -> Report {
        var report = Report()
        var sizes = [UInt64: [Snapshot]]()
        var seen = Set<LibraryFile.ID>()
        for file in files where seen.insert(file.id).inserted {
            try check(progress)
            do {
                let entry = try Snapshot(file)
                sizes[entry.bytes, default: []].append(entry)
            } catch { report.skipped.insert(file.id) }
        }
        let candidates = sizes.values.filter { $0.count > 1 }
        progress?.totalUnitCount = Int64(max(1, candidates.reduce(0) { $0 + $1.count } * 2))
        for bucket in candidates {
            var hashes = [Digest: [Snapshot]]()
            for entry in bucket {
                try check(progress)
                do {
                    let digest = try fingerprint(entry, progress: progress)
                    hashes[digest, default: []].append(entry)
                } catch is CancellationError { throw CancellationError() }
                catch { report.skipped.insert(entry.file.id); progress?.completedUnitCount += 1 }
                progress?.completedUnitCount += 1
            }
            for matches in hashes.values {
                try check(progress)
                defer { progress?.completedUnitCount += Int64(matches.count) }
                guard matches.count > 1 else { continue }
                do {
                    var sets = [[Snapshot]]()
                    for entry in matches {
                        let index = try sets.firstIndex { group in
                            try equal(group[0], entry, progress: progress)
                        }
                        if let index { sets[index].append(entry) }
                        else { sets.append([entry]) }
                    }
                    for entry in matches { try entry.validate() }
                    for set in sets where set.count > 1 {
                        report.groups.append(Group(id: set[0].file.id, bytes: set[0].bytes, files: set.map(\.file)))
                    }
                } catch is CancellationError { throw CancellationError() }
                catch {
                    // A changed representative invalidates the comparison for the entire candidate set.
                    report.skipped.formUnion(matches.map { $0.file.id })
                }
            }
        }
        try check(progress)
        report.groups.sort {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            if $0.id.batch != $1.id.batch { return $0.id.batch.uuidString < $1.id.batch.uuidString }
            return $0.id.name < $1.id.name
        }
        return report
    }

    #if canImport(CryptoKit)
    private typealias Digest = SHA256.Digest
    #else
    private typealias Digest = Int
    #endif

    private static func fingerprint(_ entry: Snapshot, progress: Progress?) throws -> Digest {
        #if canImport(CryptoKit)
        var hash = SHA256()
        #else
        // Linux SwiftPM has no CryptoKit. This transient key is never persisted.
        var hash = Hasher()
        #endif
        _ = try stream(entry, progress: progress) { data in
            #if canImport(CryptoKit)
            hash.update(data: data)
            #else
            data.withUnsafeBytes { hash.combine(bytes: $0) }
            #endif
            return true
        }
        return hash.finalize()
    }

    private static func equal(_ left: Snapshot, _ right: Snapshot, progress: Progress?) throws -> Bool {
        guard left.bytes == right.bytes else { return false }
        let other = try FileHandle(forReadingFrom: right.file.url)
        defer { try? other.close() }
        let same = try stream(left, progress: progress) { data in
            guard let chunk = try other.read(upToCount: data.count), chunk.count == data.count else {
                throw Failure.changed
            }
            return chunk == data
        }
        try right.validate()
        return same
    }

    private static func stream(_ entry: Snapshot, progress: Progress?, visit: (Data) throws -> Bool) throws -> Bool {
        let input = try FileHandle(forReadingFrom: entry.file.url)
        defer { try? input.close() }
        var remaining = entry.bytes
        while remaining > 0 {
            try check(progress)
            let count = Int(min(remaining, UInt64(chunkSize)))
            func read() throws -> Bool {
                guard let data = try input.read(upToCount: count), data.count == count else { throw Failure.changed }
                return try visit(data)
            }
            #if canImport(ObjectiveC)
            let more = try autoreleasepool { try read() }
            #else
            let more = try read()
            #endif
            if !more { return false }
            remaining -= UInt64(count)
        }
        try entry.validate()
        return true
    }
}
