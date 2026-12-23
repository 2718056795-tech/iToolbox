import Foundation
import XCTest
@testable import ToolboxCore

final class WhisperModelFileTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testPinnedDownloadAndRedirects() {
        XCTAssertEqual(WhisperModelFile.remote.lastPathComponent, "ggml-small-q5_1.bin")
        XCTAssertEqual(WhisperModelFile.sha256.count, 64)
        XCTAssertGreaterThan(Int64(182 * 1_048_576), WhisperModelFile.bytes)
        XCTAssertTrue(WhisperModelFile.accepts(WhisperModelFile.remote))
        for address in ["https://cas-bridge.xethub.hf.co/content", "https://cdn-lfs.huggingface.co/ggml"] {
            XCTAssertTrue(WhisperModelFile.accepts(URL(string: address)!))
        }
        for address in ["http://huggingface.co/file", "https://hf.co.example.org/", "https://user@hf.co/",
                        "https://huggingface.co:8080/", "https://lookalikehf.co/file", "file:///tmp/test.bin"] {
            XCTAssertFalse(WhisperModelFile.accepts(URL(string: address)!))
        }
    }

    func testModelFolderIsDistinctFromDocumentsAndHonoursCancellation() async throws {
        let folder = try directory()
        let blob = folder.appendingPathComponent(WhisperModelFile.name)
        XCTAssertFalse(ImportFormat.documents.accepts(blob))
        XCTAssertTrue(ImportFormat.whisperModel.accepts(blob))
        XCTAssertFalse(ImportFormat.whisperModel.accepts(folder.appendingPathComponent("payload.exe")))
        XCTAssertEqual(ImportFormat.whisperModel.megabyteLimit(for: blob), 182)
        let data = Data("invalid".utf8)
        try data.write(to: blob)
        XCTAssertFalse(WhisperModelFile.available(at: blob))
        do {
            try await WhisperModelDownload.fetch(into: blob, progress: Progress(totalUnitCount: 0))
            XCTFail("Existing files must remain intact")
        } catch WhisperModelFile.Issue.storage {}
        XCTAssertEqual(try Data(contentsOf: blob), data)
        let target = folder.appendingPathComponent("other.bin")
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await WhisperModelDownload.fetch(into: target, progress: Progress(totalUnitCount: 0))
        }
        do { try await job.value; XCTFail() } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    #if canImport(CryptoKit)
    func testStreamingChecksumRejectsWrongContentSizeLinkAndCancellation() async throws {
        let folder = try directory()
        let blob = folder.appendingPathComponent("sample.bin")
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        try Data("abc".utf8).write(to: blob)
        let progress = Progress(totalUnitCount: 0)
        try await WhisperModelFile.check(blob, count: 3, digest: digest, progress: progress)
        XCTAssertEqual(progress.fractionCompleted, 1)
        let link = folder.appendingPathComponent("link.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: blob)
        do {
            try await WhisperModelFile.check(link, count: 3, digest: digest, progress: nil)
            XCTFail("A symlink should never be passed to the native engine")
        } catch WhisperModelFile.Issue.invalid {}
        do {
            try await WhisperModelFile.check(blob)
            XCTFail("The digest of another file cannot stand in for the pinned model")
        } catch WhisperModelFile.Issue.invalid {}
        try Data("xyz".utf8).write(to: blob)
        do {
            try await WhisperModelFile.check(blob, count: 3, digest: digest, progress: nil)
            XCTFail("Size alone is insufficient")
        } catch WhisperModelFile.Issue.invalid {}
        progress.cancel()
        do {
            try await WhisperModelFile.check(blob, count: 3, digest: digest, progress: progress)
            XCTFail()
        } catch is CancellationError {}
    }
    #endif
}
