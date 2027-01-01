import Foundation
import XCTest
@testable import ToolboxCore

final class FolderListingTests: XCTestCase {
    /// Hold only the initial read. Subsequent reads must not wait for the
    /// first provider to acknowledge cancellation.
    private final class BlockingRead: @unchecked Sendable {
        let gate = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var calls = 0
        private var returned = false
        private var sawCancellation = false
        var count: Int { lock.withLock { calls } }
        var stopped: Bool { lock.withLock { returned && sawCancellation } }

        func read(_ cancelled: () -> Bool) throws -> [URL] {
            let first = lock.withLock { calls += 1; return calls == 1 }
            if first {
                guard gate.wait(timeout: .now() + 15) == .success else { throw CocoaError(.fileReadUnknown) }
                lock.withLock { returned = true; sawCancellation = cancelled() }
                return [URL(fileURLWithPath: "/old.pdf")]
            }
            return [URL(fileURLWithPath: "/current.pdf")]
        }
    }

    @MainActor private func eventually(_ condition: () -> Bool, file: StaticString = #filePath,
                                       line: UInt = #line) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while !condition() {
            guard clock.now < deadline else {
                XCTFail("Folder did not reach the expected state", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @MainActor func testReadsRealFolderOnFirstPresentationAndKeepsOnlyEligibleFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["Code10.PNG", "Code2.png", "image.JpG", "test.PDF", "note.txt", ".hidden.png"] {
            try Data([42]).write(to: root.appending(path: name))
        }
        try FileManager.default.createDirectory(at: root.appending(path: "Sub.png"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "Link.png"), withDestinationURL: root.appending(path: "Code2.png"))
        let listing = FolderListing(folder: FilteredFolder(url: root), format: .tableSources)
        try await eventually { if case .ready = listing.state { return true }; return false }
        guard case .ready(let files) = listing.state else { return XCTFail("No list") }
        XCTAssertEqual(files.map(\.lastPathComponent), ["Code2.png", "Code10.PNG", "image.JpG", "test.PDF"])
        XCTAssertFalse(ImportFormat.images.accepts(root.appending(path: "test.PDF")))
        XCTAssertFalse(ImportFormat.pdf.accepts(root.appending(path: "Code2.png")))
    }

    @MainActor func testSlowFolderCanFinishWithoutAnotherRead() async throws {
        let source = BlockingRead()
        defer { source.gate.signal() }
        let listing = FolderListing(warnAfter: .milliseconds(15), remaining: .seconds(10)) { try source.read($0) }
        try await eventually { listing.state == .delayed && source.count == 1 }
        source.gate.signal()
        try await eventually { listing.state == .ready([URL(fileURLWithPath: "/old.pdf")]) }
        XCTAssertEqual(source.count, 1)
        XCTAssertFalse(source.stopped)
    }

    @MainActor func testRetryCanFinishBeforeOldDirectoryReadAndLateResultIsIgnored() async throws {
        let source = BlockingRead()
        defer { source.gate.signal() }
        let listing = FolderListing(warnAfter: .milliseconds(30), remaining: .seconds(10)) { try source.read($0) }
        listing.retry()
        try await eventually { listing.state == .delayed && source.count == 1 }
        listing.retry()
        let expected = FolderListing.State.ready([URL(fileURLWithPath: "/current.pdf")])
        try await eventually { listing.state == expected }
        source.gate.signal()
        try await eventually { source.stopped }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(source.count, 2)
        XCTAssertEqual(listing.state, expected)
    }

    @MainActor func testTimeoutDoesNotWaitForProviderAndStillAllowsRetry() async throws {
        let source = BlockingRead()
        defer { source.gate.signal() }
        let listing = FolderListing(warnAfter: .milliseconds(50), remaining: .milliseconds(350)) { try source.read($0) }
        try await eventually { listing.state == .timedOut && source.count == 1 }
        listing.retry()
        let current = FolderListing.State.ready([URL(fileURLWithPath: "/current.pdf")])
        try await eventually { listing.state == current }
        source.gate.signal()
        try await eventually { source.stopped }
        XCTAssertEqual(listing.state, current)
    }

    @MainActor func testDismissalCancelsReadAndDoesNotKeepTheSheetAlive() async throws {
        let source = BlockingRead()
        defer { source.gate.signal() }
        var listing: FolderListing? = FolderListing { try source.read($0) }
        let released = { [weak listing] in listing == nil }
        try await eventually { source.count == 1 }
        listing = nil
        try await eventually { released() }
        source.gate.signal()
        try await eventually { source.stopped }
        XCTAssertEqual(source.count, 1)
    }

    @MainActor func testExplicitCancelPreventsPublicationAndTimeout() async throws {
        let source = BlockingRead()
        defer { source.gate.signal() }
        let listing = FolderListing(warnAfter: .milliseconds(25), remaining: .milliseconds(200)) { try source.read($0) }
        try await eventually { source.count == 1 && listing.state == .delayed }
        listing.cancel()
        source.gate.signal()
        try await eventually { source.stopped }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(listing.state, .delayed)
        XCTAssertEqual(source.count, 1)
    }

    @MainActor func testCannotReadEmptyAndPopulatedDirectoriesHaveDifferentResults() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let folder = FilteredFolder(url: root)
        let listing = FolderListing(folder: folder, format: .pdf)
        try await eventually { listing.state == .failed }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        listing.retry()
        try await eventually { listing.state == .ready([]) }
        let file = root.appending(path: "Page.PDF", directoryHint: .notDirectory)
        let payload = Data([42, 17, 23])
        try payload.write(to: file, options: .withoutOverwriting)
        listing.retry()
        // Foundation can return a URL relative to the enumerated directory.
        // Wait for the read, then check the actual entry and its contents.
        try await eventually { listing.state != .loading }
        guard case .ready(let entries) = listing.state else {
            return XCTFail("Unexpected result after populating the directory: \(listing.state)")
        }
        XCTAssertEqual(entries.map(\.lastPathComponent), ["Page.PDF"])
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.resolvingSymlinksInPath().path, file.resolvingSymlinksInPath().path)
        XCTAssertEqual(try OpenedImport.Version(at: entry), try OpenedImport.Version(at: file))
        print("Folder listing URL equality: \(entry == file), relative entry: \(entry.baseURL != nil)")
        let selection = await folder.check(entry)
        let imports = await ImportItem.checked([selection], format: .pdf, in: folder)
        XCTAssertEqual(imports.count, 1)
        let item = try XCTUnwrap(imports.first)
        let saved = try await item.copy(into: root)
        XCTAssertEqual(saved.name, "Page.PDF")
        XCTAssertNotEqual(saved.url.resolvingSymlinksInPath().path, file.resolvingSymlinksInPath().path)
        XCTAssertEqual(try Data(contentsOf: saved.url), payload)
        XCTAssertEqual(try Data(contentsOf: file), payload)
    }
}
