#if targetEnvironment(simulator)
import UIKit
import XCTest
@testable import iToolbox

final class MediaShareLifetimeTests: XCTestCase {
    @MainActor
    func testPDFReportAndSeparateTemporaryOwnerSurviveUntilShared() async throws {
        func present() throws -> ([URL], UIActivityViewController) {
            let report = try PDFToolFile.write("Report.txt") { try Data("first".utf8).write(to: $0) }
            let other = try MediaFolder()
            let second = other.url.appendingPathComponent("Second.txt")
            try Data("second".utf8).write(to: second)
            let urls = [report.url, second]
            return (urls, MediaShare(files: urls, retaining: [report, other]).makeActivity())
        }
        for done in [true, false] {
            let (urls, activity) = try present()
            let callback = try XCTUnwrap(activity.completionWithItemsHandler)
            defer { withExtendedLifetime((activity, callback)) {} }
            await Task.yield()
            XCTAssertEqual(try urls.map { try String(contentsOf: $0, encoding: .utf8) }, ["first", "second"])
            callback(nil, done, nil, nil)
            for _ in 0..<100 {
                if !urls.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(urls.contains(where: { FileManager.default.fileExists(atPath: $0.path) }))
        }
    }

    @MainActor
    private func activity(for batch: MediaResult) async throws -> (URL, UIActivityViewController) {
        let item = try await batch.prepared(name: "Renamed")
        let files = item.files.map(\.url)
        let controller = MediaShare(files: files, folder: item.folder).makeActivity()
        // The presenting view and its share item are gone before the activity reads.
        return (try XCTUnwrap(files.first), controller)
    }

    @MainActor
    func testTemporaryShareSurvivesDismissalUntilCompletionOrCancellation() async throws {
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let source = folder.url.appendingPathComponent("Original.png")
        let data = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 32)).pngData { context in
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 32))
        }
        try data.write(to: source)
        let batch = MediaResult(folder: folder, files: [try MediaFile(source)])
        for completed in [true, false] {
            let (url, controller) = try await activity(for: batch)
            let completion = try XCTUnwrap(controller.completionWithItemsHandler)
            defer { withExtendedLifetime((controller, completion)) {} }
            let directory = url.deletingLastPathComponent()
            XCTAssertNotEqual(directory.path, folder.url.path)
            XCTAssertEqual(url.lastPathComponent, "Renamed.png")
            await Task.yield()
            XCTAssertEqual(try Data(contentsOf: url), data)
            completion(nil, completed, nil, nil)
            for _ in 0..<100 {
                if !FileManager.default.fileExists(atPath: directory.path) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
            XCTAssertEqual(try Data(contentsOf: source), data)
        }
    }

    @MainActor
    func testPublishedCopySkipsTemporaryOwnershipAndKeepsItsName() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let folder = try MediaFolder()
        let source = folder.url.appendingPathComponent("Saved.csv")
        let data = Data("A,B\n1,2\n".utf8)
        try data.write(to: source)
        var batch = MediaResult(folder: folder, files: [try MediaFile(source)])
        let repository = Repository(root: root.appending(path: "copies"))
        batch.use(try await repository.publish([source], name: nil, operation: "table"))
        let (url, controller) = try await activity(for: batch)
        XCTAssertNil(controller.completionWithItemsHandler)
        XCTAssertEqual(url, batch.files.first?.url)
        XCTAssertEqual(url.lastPathComponent, "Saved.csv")
        XCTAssertEqual(try Data(contentsOf: url), data)
    }
}
#endif
