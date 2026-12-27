#if canImport(iToolbox)
import Foundation
import XCTest
@testable import iToolbox

final class WorkflowStoreTests: XCTestCase {
    private func location() throws -> URL {
        let root = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(root) }
        return root.appending(path: "Recipes.json")
    }

    private var recipe: Recipe {
        Recipe(name: "归档", steps: [.init(tool: .rename, text: "票据", sequenceStart: 12)])
    }

    func testUnreadableListBlocksCreatingEditingAndDeletingUntilReload() throws {
        let file = try location()
        let original = recipe
        let good = try JSONEncoder().encode([original])
        let badStep = #"{"id":"8E25F86F-F875-4BEF-9956-432A5568BD68","name":"Future","steps":[{"tool":"futureTool"}]}"#
        let mixed = Data((String(decoding: good.dropLast(), as: UTF8.self) + "," + badStep + "]").utf8)
        var store = WorkflowStore(file: file)
        for damaged in [Data(), Data(good.dropLast()), mixed, try JSONEncoder().encode([original, original])] {
            try damaged.write(to: file)
            store.reload()
            XCTAssertFalse(store.canWrite)
            XCTAssertNotNil(store.issue)
            XCTAssertThrowsError(try store.save(recipe))
            XCTAssertThrowsError(try store.save(original))
            XCTAssertThrowsError(try store.remove(original.id))
            XCTAssertEqual(try Data(contentsOf: file), damaged)
        }
        try good.write(to: file)
        XCTAssertThrowsError(try store.save(recipe))
        store.reload()
        XCTAssertTrue(store.canWrite)
        XCTAssertNil(store.issue)
        try store.save(recipe)
        XCTAssertEqual(store.recipes.count, 2)
        XCTAssertEqual(store.recipes.first?.id, original.id)
    }

    func testChangedOrMissingFileCannotBeReplacedByStaleEditor() throws {
        let file = try location()
        var first = WorkflowStore(file: file)
        var second = WorkflowStore(file: file)
        let original = recipe
        XCTAssertThrowsError(try first.save(original))
        first.reload()
        second.reload()
        try first.save(original)
        XCTAssertThrowsError(try second.save(recipe))
        second.reload()
        try second.save(recipe)
        let newest = try Data(contentsOf: file)
        XCTAssertThrowsError(try first.remove(original.id))
        XCTAssertEqual(try Data(contentsOf: file), newest)
        XCTAssertNotNil(first.issue)
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try second.save(original))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testLegacyRecipesSurviveEditAndReloadFailureKeepsReadOnlySnapshot() throws {
        let file = try location()
        let legacy = #"[{"id":"3B011532-92FB-4131-A856-AA38BB17269A","name":"Legacy","steps":[{"tool":"word"}]}]"#
        try Data(legacy.utf8).write(to: file)
        var store = WorkflowStore(file: file)
        store.reload()
        let previous = try XCTUnwrap(store.recipes.first)
        XCTAssertEqual(previous.steps.first?.sequenceStart, 1)
        XCTAssertNil(previous.steps.first?.wordMode)
        var new = recipe
        try store.save(new)
        new.name = "Edited"
        try store.save(new)
        store.reload()
        XCTAssertEqual(store.recipes.map(\.name), ["Legacy", "Edited"])
        XCTAssertEqual(store.recipes.last?.steps.first?.sequenceStart, 12)
        try store.remove(new.id)
        store.reload()
        XCTAssertEqual(store.recipes.map(\.id), [previous.id])
        let damaged = Data("[".utf8)
        try damaged.write(to: file)
        store.reload()
        XCTAssertEqual(store.recipes.map(\.id), [previous.id])
        XCTAssertFalse(store.canWrite)
        XCTAssertThrowsError(try store.remove(previous.id))
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }
}
#endif
