import Foundation
import XCTest
@testable import ToolboxCore

final class WhisperStoreTests: XCTestCase {
    private let files = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        try files.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: root)
    }

    func testInterruptedAndCancelledInstallsKeepOriginalAndPriorModel() throws {
        let store = try WhisperStore(applicationSupport: root)
        let source = root.appendingPathComponent(WhisperModelFile.name)
        let original = Data("user file".utf8)
        try original.write(to: source)
        let previous = Data("previous model".utf8)
        try previous.write(to: store.model)
        try store.beginInstall()
        let copy = store.staging.appendingPathComponent(UUID().uuidString + ".bin")
        try files.copyItem(at: source, to: copy)
        // No defer ran on the previous launch.
        let reopened = try WhisperStore(applicationSupport: root)
        try reopened.recoverInterruptedInstall()
        XCTAssertFalse(files.fileExists(atPath: copy.path))
        try reopened.beginInstall()
        let partial = reopened.staging.appendingPathComponent(WhisperModelFile.name)
        try Data([0, 1, 2]).write(to: partial)
        try reopened.finishInstall()
        XCTAssertFalse(files.fileExists(atPath: reopened.staging.path))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try Data(contentsOf: reopened.model), previous)
    }

    func testCorruptTargetCanBeRemovedOrAtomicallyReplaced() throws {
        let store = try WhisperStore(applicationSupport: root)
        let broken = Data([3])
        try broken.write(to: store.model)
        XCTAssertFalse(WhisperModelFile.available(at: store.model))
        XCTAssertTrue(store.hasFile)
        try store.removeModel()
        XCTAssertFalse(store.hasFile)
        let source = root.appendingPathComponent(WhisperModelFile.name)
        try broken.write(to: source)
        for (index, name) in [WhisperModelFile.name, UUID().uuidString + ".bin"].enumerated() {
            try store.beginInstall()
            XCTAssertThrowsError(try store.publishVerifiedCopy(source))
            let copy = store.staging.appendingPathComponent(name)
            let payload = Data([UInt8(index)])
            try payload.write(to: copy)
            // Only test the file transaction. Production first verifies SHA-256.
            try store.publishVerifiedCopy(copy)
            try store.finishInstall()
            XCTAssertEqual(try Data(contentsOf: store.model), payload)
            XCTAssertEqual(try Data(contentsOf: source), broken)
        }
    }

    func testLegacyStagingRecoveryLeavesUnknownFilesAndDirectoriesAlone() throws {
        let store = try WhisperStore(applicationSupport: root)
        let directory = store.model.deletingLastPathComponent()
        let legacy = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: legacy, withIntermediateDirectories: false)
        try Data([1]).write(to: legacy.appendingPathComponent(WhisperModelFile.name))
        let unrelated = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: unrelated, withIntermediateDirectories: false)
        let other = unrelated.appendingPathComponent("another.bin")
        try Data([2]).write(to: other)
        try store.beginInstall()
        XCTAssertFalse(files.fileExists(atPath: legacy.path))
        let unknown = store.staging.appendingPathComponent("notes.txt")
        try Data([3]).write(to: unknown)
        try store.finishInstall()
        XCTAssertThrowsError(try store.beginInstall())
        XCTAssertEqual(try Data(contentsOf: other), Data([2]))
        XCTAssertEqual(try Data(contentsOf: unknown), Data([3]))
    }

    func testSymlinksAreNeverFollowedOrDeleted() throws {
        let source = root.appendingPathComponent(WhisperModelFile.name)
        try Data([5]).write(to: source)
        let store = try WhisperStore(applicationSupport: root)
        try files.createSymbolicLink(at: store.model, withDestinationURL: source)
        try files.createSymbolicLink(at: store.staging, withDestinationURL: root)
        XCTAssertFalse(store.hasFile)
        XCTAssertThrowsError(try store.removeModel())
        XCTAssertThrowsError(try store.beginInstall())
        try store.finishInstall()
        XCTAssertTrue(files.fileExists(atPath: store.model.path))
        XCTAssertTrue(files.fileExists(atPath: store.staging.path))
        XCTAssertEqual(try Data(contentsOf: source), Data([5]))
    }

    func testRefuseRedirectedStoreAndSymlinkInsideStaging() throws {
        let store = try WhisperStore(applicationSupport: root)
        let source = root.appendingPathComponent("input.bin")
        try Data([6]).write(to: source)
        try store.beginInstall()
        let link = store.staging.appendingPathComponent(WhisperModelFile.name)
        try files.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertThrowsError(try store.publishVerifiedCopy(link))
        try store.finishInstall()
        XCTAssertTrue(files.fileExists(atPath: link.path))
        let other = root.appendingPathComponent("other", isDirectory: true)
        try files.createDirectory(at: other, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: other.appendingPathComponent("OfflineSpeech"), withDestinationURL: root)
        XCTAssertThrowsError(try WhisperStore(applicationSupport: other))
        XCTAssertEqual(try Data(contentsOf: source), Data([6]))
    }
}
