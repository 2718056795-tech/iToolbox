#if targetEnvironment(simulator)
import Foundation
import XCTest
@testable import iToolbox

final class ArchiveEngineTests: XCTestCase {
    private final class CancelAfterFirst: Progress, @unchecked Sendable {
        override var completedUnitCount: Int64 {
            didSet { if completedUnitCount == 1 { cancel() } }
        }
    }

    private func archive(_ entries: [(String, String)], in folder: URL, name: String = "Items.zip") throws -> URL {
        let file = folder.appending(path: name)
        try Data().write(to: file, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var zip = OfficeArchive(file: handle)
        for (path, body) in entries { try zip.add(path, body) }
        try zip.finish()
        return file
    }

    private func unpack(_ urls: [URL], _ folder: URL) throws -> DocumentProduct {
        try ArchiveEngine.unpack(urls, into: folder, progress: Progress(totalUnitCount: 1))
    }

    private func names(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    func testPasswordVisibilityUsesHeadersAcrossTheSelection() async throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let zip = try archive([("a.txt", "sample")], in: job, name: "renamed.rar")
        let rar4 = job.appending(path: "renamed.zip")
        let rar5 = job.appending(path: "no-extension")
        try Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]).write(to: rar4)
        try Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]).write(to: rar5)
        XCTAssertEqual(try UniversalArchive.detect(rar4), .rar)
        XCTAssertEqual(try UniversalArchive.detect(rar5), .rar)
        XCTAssertEqual(try UniversalArchive.detect(zip), .zip)
        let otherHeaders: [(String, [UInt8])] = [
            ("a.7z", [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]),
            ("a.tgz", [0x1F, 0x8B]), ("a.tbz2", [0x42, 0x5A, 0x68]),
            ("a.txz", [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]),
            ("a.lz4", [0x04, 0x22, 0x4D, 0x18]),
            ("legacy.tar", Array(repeating: 0, count: 512)),
            ("a.LZMA", [0x5D, 0x00, 0x00, 0x80, 0x00] + Array(repeating: 0xFF, count: 8))
        ]
        var others = [zip]
        for (name, header) in otherHeaders {
            let file = job.appending(path: name)
            try Data(header).write(to: file)
            others.append(file)
        }
        let tar = job.appending(path: "tar.bin")
        try (Data(repeating: 0, count: 257) + Data("ustar\0".utf8)).write(to: tar)
        others.append(tar)

        let empty = await UniversalArchive.shouldShowPassword(for: [])
        XCTAssertFalse(empty)
        let unsupported = await UniversalArchive.shouldShowPassword(for: others)
        XCTAssertFalse(unsupported)
        for selection in [[rar4], [rar5], others + [rar4], [rar5] + others] {
            let visible = await UniversalArchive.shouldShowPassword(for: selection)
            XCTAssertTrue(visible)
        }
    }

    func testPasswordVisibilityKeepsUnknownAndUnreadableInputsAvailable() async throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let zip = try archive([("a.txt", "sample")], in: job)
        let unknown = job.appending(path: "unknown.bin")
        let empty = job.appending(path: "empty.zip")
        let truncated = job.appending(path: "short.tar")
        try Data("unknown".utf8).write(to: unknown)
        try Data().write(to: empty)
        try Data([0x52, 0x61, 0x72]).write(to: truncated)
        XCTAssertEqual(try UniversalArchive.detect(unknown), .zip)
        for file in [unknown, empty, truncated, job.appending(path: "missing.7z")] {
            let visible = await UniversalArchive.shouldShowPassword(for: [zip, file])
            XCTAssertTrue(visible, file.lastPathComponent)
        }
    }

    func testTreeContainsOnlyExtractedItemsAndLegacyCallStillFlattens() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let zip = try archive([("one/a.txt", "first"), ("two/inner/a.txt", "second"), ("empty/", ""),
                               ("one/", ""), ("root #%.txt", "third")], in: job)
        let result = try unpack([zip], job)
        let root = try XCTUnwrap(result.archiveFolder)
        XCTAssertEqual(root.lastPathComponent, "Items")
        XCTAssertEqual(try names(root), ["empty", "one", "root #%.txt", "two"])
        XCTAssertEqual(try names(root.appending(path: "empty")), [])
        XCTAssertEqual(result.files.map(\.path), ["one/a.txt", "two/inner/a.txt", "root #%.txt"].map {
            root.appending(path: $0).path
        })
        XCTAssertEqual(try result.files.map { try String(contentsOf: $0, encoding: .utf8) }, ["first", "second", "third"])
        let flat = try ArchiveEngine.run([zip], into: job, extract: true, progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(flat.map(\.lastPathComponent), ["a.txt", "a (2).txt", "root #%.txt"])
        XCTAssertEqual(try flat.map { try Data(contentsOf: $0) }, try result.files.map { try Data(contentsOf: $0) })
    }

    func testMultipleArchivesHaveDistinctFoldersAndNoSharedStage() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let other = try DocumentDisk.directory(job.appending(path: "second"))
        let first = try archive([("x.txt", "first")], in: job, name: "A.v2.zip")
        let second = try archive([("x.txt", "second")], in: other, name: "a.v2.zip")
        let result = try unpack([first, second], job)
        let root = try XCTUnwrap(result.archiveFolder)
        XCTAssertEqual(try names(root), ["A.v2", "a.v2 (2)"])
        XCTAssertEqual(result.files.map { $0.deletingLastPathComponent().lastPathComponent }, ["A.v2", "a.v2 (2)"])
        let next = try unpack([first, second], job)
        XCTAssertNotEqual(next.archiveFolder, root)
        XCTAssertEqual(try result.files.map { try String(contentsOf: $0, encoding: .utf8) }, ["first", "second"])
    }

    func testFlatNumberingAndDeflateRoundTrip() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let inputs = try ["A.txt", "a (2).txt", "a.txt"].enumerated().map { index, name in
            let folder = try DocumentDisk.directory(job.appending(path: "\(index)"))
            let file = folder.appending(path: name)
            try Data(repeating: UInt8(index), count: 100_000).write(to: file)
            return file
        }
        let zip = try ArchiveEngine.run(inputs, into: job, extract: false, progress: Progress(totalUnitCount: 1))
        let result = try unpack(zip, job)
        XCTAssertNil(result.archiveFolder)
        XCTAssertEqual(result.files.map(\.lastPathComponent), ["A.txt", "a (2).txt", "a (3).txt"])
        XCTAssertEqual(try result.files.map { try Data(contentsOf: $0) }, try inputs.map { try Data(contentsOf: $0) })
        let repeated = try archive([("sub/x", "first"), ("sub/x", "second")], in: job)
        let numbered = try unpack([repeated], job)
        XCTAssertEqual(numbered.files.map(\.lastPathComponent), ["x", "x (2)"])
        XCTAssertEqual(try numbered.files.map { try String(contentsOf: $0, encoding: .utf8) }, ["first", "second"])
    }

    func testUTF8DirectoriesAndCaseCollisionsRemainSeparate() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let zip = try archive([("资料/Report/明细.txt", "one"), ("资料/report/明细.txt", "two"),
                               ("资料/Report/other.txt", "three")], in: job)
        let result = try unpack([zip], job)
        let root = try XCTUnwrap(result.archiveFolder)
        XCTAssertEqual(result.files.map(\.path), ["资料/Report/明细.txt", "资料/report (2)/明细.txt",
                                                   "资料/Report/other.txt"].map { root.appending(path: $0).path })
        XCTAssertEqual(try result.files.map { try String(contentsOf: $0, encoding: .utf8) }, ["one", "two", "three"])
    }

    func testEquivalentUnicodeParentsKeepTheirOwnChildrenAndEmptyDirectories() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let first = "组/caf\u{e9}"
        let second = "组/cafe\u{301}"
        let zip = try archive([(first + "/x.txt", "one"), (second + "/x.txt", "two"),
                               (second + "/空/内/", ""), (first + "/more.txt", "three"),
                               (second + "/more.txt", "four"), (first + "/x.txt", "five")], in: job)
        let source = try Data(contentsOf: zip)
        let batch = try ArchiveEngine.extractBatch([zip], into: job, progress: Progress(totalUnitCount: 1))
        let output = try ArchiveEngine.pack(batch.product.files, into: job, progress: Progress(totalUnitCount: 1),
                                            tree: batch.tree)
        let reopened = try unpack(output, job)
        for result in [batch.product, reopened] {
            let root = try XCTUnwrap(result.archiveFolder)
            let paths = result.files.map { $0.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/") }
            XCTAssertEqual(paths, [first + "/x.txt", second + " (2)/x.txt", first + "/more.txt",
                                   second + " (2)/more.txt", first + "/x (2).txt"])
            XCTAssertEqual(try names(root.appending(path: second + " (2)/空/内")), [])
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: first + "/空").path))
            XCTAssertEqual(try result.files.map { try String(contentsOf: $0, encoding: .utf8) },
                           ["one", "two", "three", "four", "five"])
        }
        XCTAssertEqual(try Data(contentsOf: zip), source)
    }

    func testRepackRejectsChangedInputsRedirectedParentsAndMissingDirectories() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let target = try DocumentDisk.directory(job.appending(path: "out"))
        let zip = try archive([("a.txt", "first"), ("nested/sub/a.txt", "second"), ("empty/", "")], in: job)
        let batch = try ArchiveEngine.extractBatch([zip], into: job, progress: Progress(totalUnitCount: 1))
        let root = try XCTUnwrap(batch.product.archiveFolder)
        let files = batch.product.files
        func pack(_ input: [URL], progress: Progress = Progress(totalUnitCount: 1)) throws -> [URL] {
            try ArchiveEngine.pack(input, into: target, progress: progress, tree: batch.tree)
        }
        XCTAssertThrowsError(try pack(Array(files.reversed())))
        XCTAssertThrowsError(try pack([try XCTUnwrap(files.first)]))
        let fm = FileManager.default
        let alias = job.appending(path: "destination-link")
        try fm.createSymbolicLink(at: alias, withDestinationURL: target)
        for destination in [alias, root, root.appending(path: "nested")] {
            XCTAssertThrowsError(try ArchiveEngine.pack(files, into: destination, progress: Progress(totalUnitCount: 1),
                                                        tree: batch.tree))
        }
        let nested = root.appending(path: "nested")
        let moved = job.appending(path: "moved")
        try fm.moveItem(at: nested, to: moved)
        try fm.createSymbolicLink(at: nested, withDestinationURL: moved)
        XCTAssertThrowsError(try pack(files))
        try fm.removeItem(at: nested)
        try fm.moveItem(at: moved, to: nested)
        let empty = root.appending(path: "empty")
        try fm.moveItem(at: empty, to: moved)
        XCTAssertThrowsError(try pack(files))
        try fm.moveItem(at: moved, to: empty)
        let cancelled = CancelAfterFirst(parent: nil, userInfo: nil)
        XCTAssertThrowsError(try pack(files, progress: cancelled)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try names(target), [])
        let existing = target.appending(path: "Archive.zip")
        try Data([42]).write(to: existing, options: .withoutOverwriting)
        XCTAssertThrowsError(try pack(files))
        XCTAssertEqual(try Data(contentsOf: existing), Data([42]))
        XCTAssertEqual(try files.map { try String(contentsOf: $0, encoding: .utf8) }, ["first", "second"])
    }

    func testDeflateCannotWritePastDeclaredSize() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let target = try DocumentDisk.directory(job.appending(path: "out"))
        let input = job.appending(path: "test.bin")
        try Data(repeating: 81, count: 100_000).write(to: input)
        let zip = try XCTUnwrap(ArchiveEngine.run([input], into: job, extract: false,
                                                  progress: Progress(totalUnitCount: 1)).first)
        var data = try Data(contentsOf: zip)
        let header = try XCTUnwrap(data.range(of: Data([0x50, 0x4b, 1, 2]), options: .backwards)?.lowerBound)
        // Both headers agree, but the actual stream yields more than one byte.
        for position in [22, header + 24] {
            data.replaceSubrange(position..<(position + 4), with: [1, 0, 0, 0])
        }
        try data.write(to: zip)
        var directory = ArchiveDirectory()
        XCTAssertEqual(try directory.inspect(zip) {}.first?.size, 1)
        XCTAssertThrowsError(try unpack([zip], target))
        XCTAssertEqual(try names(target), [])
    }

    func testInvalidPathsAndConflictingKindsLeaveNoOutput() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let target = try DocumentDisk.directory(job.appending(path: "out"))
        let sentinel = target.appending(path: "keep")
        try Data([13]).write(to: sentinel)
        let bad = ["/absolute", "../escape", "dir/../../x", "dir//x", "dir/./x", "x\\y", "C:/x",
                   "dir/../", "bad\u{0}file", "a.txt/child", "x\u{01}y", String(repeating: "a/", count: 33) + "f"]
        for (i, path) in bad.enumerated() {
            let zip = try archive([("a.txt", "good"), (path, path.hasSuffix("/") ? "" : "bad")],
                                  in: job, name: "\(i).zip")
            XCTAssertThrowsError(try unpack([zip], target), "Accepted path at index \(i)")
            XCTAssertEqual(try names(target), ["keep"])
        }
        let empty = try archive([("dir/", ""), ("empty.txt", "")], in: job)
        XCTAssertThrowsError(try unpack([empty], target)) { error in
            XCTAssertTrue(error.localizedDescription.contains(empty.lastPathComponent))
            XCTAssertTrue(error.localizedDescription.contains("empty.txt"))
            XCTAssertTrue(error.localizedDescription.contains(tr("空文件", "empty file")))
        }
        XCTAssertEqual(try names(target), ["keep"])
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([13]))
    }

    func testCorruptPayloadEncryptedTailAndSymlinkRejectWholeBatch() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let target = try DocumentDisk.directory(job.appending(path: "out"))
        let good = try archive([("first.txt", "good")], in: job)
        let bad = try archive([("valid.txt", "still good"), ("link", "bad-payload")], in: job, name: "bad.zip")
        let original = try Data(contentsOf: bad)
        let header = try XCTUnwrap(original.range(of: Data([0x50, 0x4b, 1, 2]), options: .backwards)?.lowerBound)
        let payload = try XCTUnwrap(original.range(of: Data("bad-payload".utf8))?.lowerBound)
        for index in [payload, header, header + 8, header + 41] {
            var data = original
            if index == header + 41 {
                data[header + 5] = 3
                data[index] = 0xa0  // Unix S_IFLNK.
            } else {
                data[index] ^= 1
            }
            try data.write(to: bad)
            XCTAssertThrowsError(try unpack([good, bad], target))
            XCTAssertEqual(try names(target), [])
        }
    }

    func testSymlinksCannotRedirectInputOrDestination() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let target = try DocumentDisk.directory(job.appending(path: "target"))
        let zip = try archive([("nested/test.txt", "sample")], in: job)
        let alias = job.appending(path: "alias.zip")
        let destination = job.appending(path: "alias-folder")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: zip)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: target)
        XCTAssertThrowsError(try unpack([alias], target))
        XCTAssertThrowsError(try unpack([zip], destination))
        XCTAssertEqual(try names(target), [])
    }

    func testCancelAfterFirstArchiveAndCompressionFailurePreserveExistingFiles() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let target = try DocumentDisk.directory(job.appending(path: "out"))
        let zip = try archive([("one/a.txt", "good")], in: job)
        // Progress subclasses must use the designated initializer on both
        // Darwin and swift-corelibs-foundation.
        let progress = CancelAfterFirst(parent: nil, userInfo: nil)
        progress.totalUnitCount = 2
        XCTAssertThrowsError(try ArchiveEngine.unpack([zip, zip], into: target, progress: progress)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(try names(target), [])
        let missing = job.appending(path: "missing")
        XCTAssertThrowsError(try ArchiveEngine.run([zip, missing], into: target, extract: false,
                                                   progress: Progress(totalUnitCount: 2)))
        XCTAssertEqual(try names(target), [])
        let existing = target.appending(path: "Archive.zip")
        try Data([77]).write(to: existing)
        XCTAssertThrowsError(try ArchiveEngine.run([zip], into: target, extract: false, progress: Progress(totalUnitCount: 1)))
        XCTAssertEqual(try Data(contentsOf: existing), Data([77]))
    }

    func testRarRequiresDistinctSourcePathsBeforeOutputNumbering() throws {
        var paths = UniversalArchive.RarPaths()
        try paths.record("notes", directory: true)
        try paths.record("notes", directory: true)
        for name in ["notes/a.txt", "other/a.txt", "notes/A.txt", "caf\u{e9}.txt"] {
            try paths.record(name, directory: false)
        }
        for duplicate in ["notes/a.txt", "cafe\u{301}.txt", "notes"] {
            XCTAssertThrowsError(try paths.record(duplicate, directory: false))
        }
        XCTAssertThrowsError(try paths.record("notes/a.txt", directory: true))
    }

    func testEncryptedAndSplitZipExplainTheUnsupportedFormatAndRollBack() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let out = try DocumentDisk.directory(job.appending(path: "out"))
        let good = try archive([("a.txt", "first")], in: job)
        let file = try archive([("b.txt", "second")], in: job, name: "next.zip")
        let original = try Data(contentsOf: file)
        let header = try XCTUnwrap(original.range(of: Data([0x50, 0x4b, 1, 2]))?.lowerBound)
        var encrypted = original
        encrypted[6] |= 1
        encrypted[header + 8] |= 1
        var split = original
        split[split.count - 18] = 1
        for (data, reason) in [(encrypted, tr("加密 ZIP", "Encrypted ZIP")), (split, tr("分卷 ZIP", "Split ZIP"))] {
            try data.write(to: file)
            XCTAssertThrowsError(try unpack([good, file], out)) { error in
                XCTAssertTrue(error.localizedDescription.contains(reason))
            }
            XCTAssertEqual(try names(out), [])
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }

    func testTarDuplicateNamesAndDirectorySurviveZipRoundTrip() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let tar = job.appending(path: "input.tar")
        let bodies = [Data("one".utf8), Data("two".utf8), Data(repeating: 65, count: ArchiveOutput.chunkSize + 7)]
        try UniversalArchive.makeTar([
            ("docs/empty/", true, Data()), ("docs/A.txt", false, bodies[0]),
            ("docs/a (2).txt", false, bodies[1]), ("docs/a.txt", false, bodies[2])
        ]).write(to: tar)
        let progress = Progress(totalUnitCount: 1)
        let batch = try ArchiveEngine.extractBatch([tar], into: job, progress: progress)
        let zip = try ArchiveEngine.pack(batch.product.files, into: job, progress: progress, tree: batch.tree)
        XCTAssertEqual(progress.completedUnitCount, 4)
        XCTAssertEqual(progress.totalUnitCount, 4)
        for result in [batch.product, try unpack(zip, job)] {
            let root = try XCTUnwrap(result.archiveFolder)
            XCTAssertEqual(try names(root.appending(path: "docs/empty")), [])
            XCTAssertEqual(result.files.map(\.lastPathComponent), ["A.txt", "a (2).txt", "a (3).txt"])
            XCTAssertEqual(try result.files.map { try Data(contentsOf: $0) }, bodies)
        }
    }

    func testGzipMembersPreserveTheWholeFileAndSplitTarHeader() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let file = job.appending(path: "rows.gz")
        let first = try UniversalArchive.makeGzip(Data("first\n".utf8), fileName: "rows.txt")
        let second = try UniversalArchive.makeGzip(Data("second\n".utf8))
        try (first + second).write(to: file)
        let result = try unpack([file], job)
        XCTAssertEqual(result.files.map(\.lastPathComponent), ["rows.txt"])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(result.files.first)), Data("first\nsecond\n".utf8))
        let out = try DocumentDisk.directory(job.appending(path: "incomplete"))
        try (first + second.dropLast(1)).write(to: file)
        XCTAssertThrowsError(try unpack([file], out))
        XCTAssertEqual(try names(out), [])

        let tar = UniversalArchive.makeTar([("folder/item", false, Data("joined".utf8))])
        let part1 = try UniversalArchive.makeGzip(Data(tar.prefix(259)))
        let part2 = try UniversalArchive.makeGzip(Data(tar.dropFirst(259)))
        try (part1 + part2).write(to: file)
        let opened = try unpack([file], job)
        XCTAssertEqual(opened.files.map(\.lastPathComponent), ["item"])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(opened.files.first)), Data("joined".utf8))
    }

    func testGzipTextWithIncidentalUstarRemainsAFileUnlessNamedAsTar() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let short = Data((String(repeating: "a", count: 256) + "custard").utf8)
        let long = short + Data(repeating: 97, count: 512)
        let file = job.appending(path: "report.txt.gz")
        let out = try DocumentDisk.directory(job.appending(path: "out"))
        for body in [short, long] {
            let compressed = try UniversalArchive.makeGzip(Data(body.prefix(259)))
                + UniversalArchive.makeGzip(Data(body.dropFirst(259)))
            try compressed.write(to: file)
            let product = try unpack([file], job)
            XCTAssertEqual(product.files.map(\.lastPathComponent), ["report.txt"])
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(product.files.first)), body)
            for name in ["report.tgz", "report.TAR.GZ"] {
                let hinted = job.appending(path: name)
                try compressed.write(to: hinted)
                XCTAssertThrowsError(try unpack([hinted], out)) { error in
                    XCTAssertTrue(error.localizedDescription.contains("TAR"))
                    XCTAssertTrue(error.localizedDescription.contains(name))
                }
                XCTAssertEqual(try names(out), [])
            }
        }
    }

    func testConfirmedTarRejectsDamagedLaterHeaderAndNonPaddingAfterEnd() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let out = try DocumentDisk.directory(job.appending(path: "out"))
        let good = UniversalArchive.makeTar([("first", false, Data([1])), ("last.txt", false, Data([2]))])
        var damaged = good
        let second = try XCTUnwrap(good.range(of: Data("last.txt".utf8), options: .backwards)?.lowerBound)
        damaged[second] ^= 1
        let file = job.appending(path: "hidden.gz")
        for data in [damaged, good + good, Data(good.dropLast())] {
            try UniversalArchive.makeGzip(data).write(to: file)
            XCTAssertThrowsError(try unpack([file], out)) { error in
                XCTAssertTrue(error.localizedDescription.contains("TAR"))
                XCTAssertTrue(error.localizedDescription.contains(file.lastPathComponent))
            }
            XCTAssertEqual(try names(out), [])
        }
        damaged = good
        damaged[0] ^= 1
        let explicit = job.appending(path: "explicit.tar.gz")
        try UniversalArchive.makeGzip(damaged).write(to: explicit)
        XCTAssertThrowsError(try unpack([explicit], out)) { error in
            XCTAssertTrue(error.localizedDescription.contains("TAR"))
            XCTAssertTrue(error.localizedDescription.contains(explicit.lastPathComponent))
        }
        XCTAssertEqual(try names(out), [])
    }

    func testStagedGzipPreservesDuplicateNamesCRCAndZipNonemptyRule() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let out = try DocumentDisk.directory(job.appending(path: "out"))
        let bodies = [Data(repeating: 1, count: ArchiveOutput.chunkSize + 513), Data("second".utf8)]
        let inputs = try bodies.enumerated().map { index, body in
            let file = job.appending(path: "in\(index).gz")
            try UniversalArchive.makeGzip(body, fileName: "same.txt").write(to: file)
            return file
        }
        let progress = Progress(totalUnitCount: 1)
        let batch = try ArchiveEngine.extractBatch(inputs, into: job, progress: progress, preserveFolders: false)
        let zip = try ArchiveEngine.pack(batch.product.files, into: job, progress: progress, tree: batch.tree)
        for product in [batch.product, try unpack(zip, job)] {
            XCTAssertEqual(product.files.map(\.lastPathComponent), ["same.txt", "same (2).txt"])
            XCTAssertEqual(try product.files.map { try Data(contentsOf: $0) }, bodies)
        }
        let empty = job.appending(path: "empty.txt")
        try Data().write(to: empty)
        XCTAssertThrowsError(try ArchiveEngine.pack([empty], into: out, progress: progress))
        XCTAssertEqual(try names(out), [])
    }

    func testGzipBudgetFailureDoesNotPublishOrLeaveASpool() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let file = job.appending(path: "multi.gz")
        let bytes = try UniversalArchive.makeGzip(Data([1, 2])) + UniversalArchive.makeGzip(Data([3, 4]))
        try bytes.write(to: file)
        var budget = ArchiveDirectory()
        try budget.reserve(entries: 0, bytes: ArchiveDirectory.byteLimit - 3)
        XCTAssertThrowsError(try UniversalArchive.readEntries(
            from: file, format: .gzip, password: nil, progress: Progress(totalUnitCount: 1),
            staging: job, budget: &budget
        ) { _, _ in XCTFail("Unexpected output") }) { error in
            guard case ArchiveDirectory.Failure.limit = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(budget.remainingBytes, 3)
        XCTAssertEqual(try names(job), ["multi.gz"])
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testTarFailureDiscardsEarlierFilesInPlainAndCompressedBatches() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let out = try DocumentDisk.directory(job.appending(path: "out"))
        let sentinel = out.appending(path: "keep")
        try Data([7]).write(to: sentinel)
        let good = try archive([("first.txt", "keep this input")], in: job)
        let tar = UniversalArchive.makeTar([("ok", false, Data([1])), ("empty.txt", false, Data())])
        let gz = try UniversalArchive.makeGzip(tar)
        let emptyGzip = try UniversalArchive.makeGzip(Data(), fileName: "empty.txt")
        for (name, data) in [("normal.tar", tar), ("hidden.gz", gz), ("normal.tgz", gz), ("blank.gz", emptyGzip)] {
            let file = job.appending(path: name)
            try data.write(to: file)
            XCTAssertThrowsError(try unpack([good, file], out)) { error in
                XCTAssertTrue(error.localizedDescription.contains(name))
                XCTAssertTrue(error.localizedDescription.contains("empty.txt"))
                XCTAssertTrue(error.localizedDescription.contains(tr("空文件", "empty file")))
            }
            XCTAssertEqual(try names(out), ["keep"])
            XCTAssertEqual(try Data(contentsOf: sentinel), Data([7]))
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }

    func testRecognizedCompressedTarPropagatesBudgetAndCancellation() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let tar = UniversalArchive.makeTar([("first", false, Data([1])), ("next", false, Data([2]))])
        let compressed = try UniversalArchive.makeGzip(tar)
        for name in ["hidden.gz", "hinted.tgz"] {
            let file = job.appending(path: name)
            try compressed.write(to: file)
            for cancel in [false, true] {
                let progress = Progress(totalUnitCount: 1)
                var budget = ArchiveDirectory()
                try budget.reserve(entries: ArchiveDirectory.entryLimit - 1, bytes: 0)
                var received = [String]()
                XCTAssertThrowsError(try UniversalArchive.readEntries(
                    from: file, format: .gzip, password: nil, progress: progress,
                    staging: job, budget: &budget
                ) { path, _ in
                    received.append(path)
                    if cancel { progress.cancel() }
                }) { error in
                    if cancel { return XCTAssertTrue(error is CancellationError) }
                    guard case ArchiveDirectory.Failure.limit = error else { return XCTFail("\(error)") }
                }
                XCTAssertEqual(received, ["first"])
            }
        }
    }

    func testTarTarGzAndSingleGzipExtractWithDirectoryTreeAndSafetyChecks() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }

        // 1. Plain .tar with nested folders and leading ./ prefix
        let tarData = UniversalArchive.makeTar([
            ("./docs/", true, Data()),
            ("./docs/说明.txt", false, Data("你好 TAR".utf8)),
            ("root.txt", false, Data("top".utf8))
        ])
        let tarURL = job.appending(path: "pack.tar")
        try tarData.write(to: tarURL)
        XCTAssertEqual(try UniversalArchive.detect(tarURL), .tar)

        let tarOut = try DocumentDisk.directory(job.appending(path: "out-tar"))
        let tarResult = try unpack([tarURL], tarOut)
        let tarRoot = try XCTUnwrap(tarResult.archiveFolder)
        XCTAssertEqual(tarRoot.lastPathComponent, "pack")
        XCTAssertEqual(try tarResult.files.map { try String(contentsOf: $0, encoding: .utf8) }, ["你好 TAR", "top"])

        // 2. Compound .tar.gz strips .tar.gz for root folder name
        let tgzData = try UniversalArchive.makeGzip(tarData, fileName: "pack.tar")
        let tgzURL = job.appending(path: "release.tar.gz")
        try tgzData.write(to: tgzURL)
        XCTAssertEqual(try UniversalArchive.detect(tgzURL), .gzip)
        XCTAssertEqual(UniversalArchive.archiveStem(for: tgzURL), "release")

        let tgzOut = try DocumentDisk.directory(job.appending(path: "out-tgz"))
        let tgzResult = try unpack([tgzURL], tgzOut)
        XCTAssertEqual(tgzResult.archiveFolder?.lastPathComponent, "release")
        XCTAssertEqual(try tgzResult.files.map { try String(contentsOf: $0, encoding: .utf8) }, ["你好 TAR", "top"])

        // 3. Single-file .gz restores inner filename from GZIP header
        let gzData = try UniversalArchive.makeGzip(Data("single-gz-body".utf8), fileName: "report.csv")
        let gzURL = job.appending(path: "report.csv.gz")
        try gzData.write(to: gzURL)
        let gzOut = try DocumentDisk.directory(job.appending(path: "out-gz"))
        let gzResult = try unpack([gzURL], gzOut)
        XCTAssertEqual(gzResult.files.map(\.lastPathComponent), ["report.csv"])
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(gzResult.files.first), encoding: .utf8), "single-gz-body")

        // 4. Reject TAR path traversal and symbolic links
        let badTar = UniversalArchive.makeTar([("../escape.txt", false, Data("nope".utf8))])
        let badURL = job.appending(path: "bad.tar")
        try badTar.write(to: badURL)
        let badOut = try DocumentDisk.directory(job.appending(path: "out-bad"))
        XCTAssertThrowsError(try unpack([badURL], badOut))
        XCTAssertEqual(try names(badOut), [])

        let linkTar = UniversalArchive.makeTarSymlink(name: "link.txt", target: "/etc/passwd")
        let linkURL = job.appending(path: "link.tar")
        try linkTar.write(to: linkURL)
        XCTAssertThrowsError(try unpack([linkURL], badOut))
        XCTAssertEqual(try names(badOut), [])

        // 5. Magic byte detection for 7z and RAR signatures & ImportFormat support
        let sevenZ = job.appending(path: "sample.7z")
        try Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C, 0x00, 0x04]).write(to: sevenZ)
        XCTAssertEqual(try UniversalArchive.detect(sevenZ), .sevenZip)
        XCTAssertTrue(ImportFormat.zipArchive.accepts(sevenZ))

        let rar = job.appending(path: "sample.rar")
        try Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]).write(to: rar)
        XCTAssertEqual(try UniversalArchive.detect(rar), .rar)
        XCTAssertTrue(ImportFormat.zipArchive.accepts(rar))
    }
}
#endif
