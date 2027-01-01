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
        XCTAssertThrowsError(try second.saveCopyAfterReload(original))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testRunningStaleWorkflowRequiresReloadEvenBeforeAnotherSave() async throws {
        let file = try location()
        var store = WorkflowStore(file: file)
        store.reload()
        var item = Recipe(name: "水印", steps: [DocumentStep(tool: .watermark, text: "Old")])
        try store.save(item)
        var other = store
        let check = try XCTUnwrap(store.checkBeforeRunning(item.id))
        item.steps[0].text = "New"
        try other.save(item)
        let newest = try Data(contentsOf: file)
        let stale = await check.matchesDisk()
        XCTAssertFalse(stale)
        XCTAssertNil(store.checkedRecipe(check, matches: stale))
        XCTAssertNil(store.checkBeforeRunning(item.id))
        XCTAssertFalse(store.canWrite)
        XCTAssertNotNil(store.issue)
        store.reload()
        XCTAssertNil(store.checkedRecipe(check, matches: true))
        XCTAssertNil(store.checkedRecipe(check, matches: false))
        XCTAssertTrue(store.canWrite)
        let latest = try XCTUnwrap(store.checkBeforeRunning(item.id))
        let accepted = await latest.matchesDisk()
        XCTAssertTrue(accepted)
        XCTAssertEqual(store.checkedRecipe(latest, matches: accepted)?.steps.first?.text, "New")
        XCTAssertEqual(try Data(contentsOf: file), newest)
    }

    func testMissingAndUnreadableWorkflowsCannotRunFromAnOldList() async throws {
        let file = try location()
        let item = recipe
        var store = WorkflowStore(file: file)
        store.reload()
        try store.save(item)
        let check = try XCTUnwrap(store.checkBeforeRunning(item.id))
        try FileManager.default.removeItem(at: file)
        let vanished = await check.matchesDisk()
        XCTAssertFalse(vanished)
        XCTAssertNil(store.checkedRecipe(check, matches: vanished))
        XCTAssertNil(store.checkBeforeRunning(item.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let corrupt = Data("[".utf8)
        try corrupt.write(to: file)
        store.reload()
        XCTAssertEqual(store.recipes.first?.id, item.id)
        XCTAssertNil(store.checkBeforeRunning(item.id))
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
    }

    func testConflictRecoveryKeepsNewerEditsAndCreatesOneIndependentCopy() throws {
        let file = try location()
        var store = WorkflowStore(file: file)
        store.reload()
        var original = recipe
        try store.save(original)
        var stale = store
        var draft = original
        draft.steps[0].sequenceStart = 83
        original.steps[0].sequenceStart = 27
        try store.save(original)
        var slides = DocumentStep(tool: .slides)
        slides.slideAspect = .wide
        try store.save(Recipe(name: original.name + tr(" 副本", " Copy"), steps: [slides]))
        let latest = try Data(contentsOf: file)
        XCTAssertThrowsError(try stale.save(draft))
        XCTAssertFalse(stale.canWrite)
        XCTAssertEqual(try Data(contentsOf: file), latest)
        try stale.saveCopyAfterReload(draft)
        XCTAssertTrue(stale.canWrite)
        XCTAssertNil(stale.issue)
        stale.reload()
        XCTAssertEqual(stale.recipes.count, 3)
        XCTAssertEqual(stale.recipes.first?.id, original.id)
        XCTAssertEqual(stale.recipes.first?.steps.first?.sequenceStart, 27)
        XCTAssertEqual(stale.recipes.dropFirst().first?.steps.first?.slideAspect, .wide)
        let copy = try XCTUnwrap(stale.recipes.last)
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.steps.first?.sequenceStart, 83)
        XCTAssertEqual(Set(stale.recipes.map(\.name)).count, 3)
        XCTAssertEqual(draft.id, original.id)
    }

    func testFailedCopyLeavesEditorBlockedAndDraftRetryable() throws {
        let file = try location()
        var store = WorkflowStore(file: file)
        store.reload()
        var draft = recipe
        try store.save(draft)
        let intact = try Data(contentsOf: file)
        let broken = Data(intact.dropLast())
        try broken.write(to: file)
        draft.name = "Edited"
        XCTAssertThrowsError(try store.save(draft))
        XCTAssertThrowsError(try store.saveCopyAfterReload(draft))
        XCTAssertFalse(store.canWrite)
        XCTAssertEqual(store.recipes.map(\.name), ["归档"])
        XCTAssertEqual(try Data(contentsOf: file), broken)
        try intact.write(to: file)
        XCTAssertThrowsError(try store.save(draft))
        try store.saveCopyAfterReload(draft)
        store.reload()
        XCTAssertEqual(store.recipes.map(\.name), ["归档", "Edited"])
    }

    func testInvalidAndUnencodableDraftsNeverReplaceTheGoodList() throws {
        let file = try location()
        var store = WorkflowStore(file: file)
        store.reload()
        let original = recipe
        try store.save(original)
        let good = try Data(contentsOf: file)
        let repeated = DocumentStep(tool: .split)
        var draft = original
        let invalid: [[DocumentStep]] = [
            [], [repeated, repeated], [.init(tool: .ocr), repeated],
            [.init(tool: .sign, text: "fallback")],
            [.init(tool: .watermark, text: "stamp", ink: Data([1]))],
        ]
        for steps in invalid {
            draft.steps = steps
            XCTAssertThrowsError(try store.save(draft))
        }
        draft.steps = original.steps
        draft.steps[0].mark.opacity = .nan
        XCTAssertThrowsError(try store.save(draft))
        XCTAssertTrue(store.canWrite)
        XCTAssertEqual(store.recipes.first?.steps.first?.tool, .rename)
        XCTAssertEqual(try Data(contentsOf: file), good)
        draft.steps = original.steps
        draft.name = "Corrected"
        try store.save(draft)
        store.reload()
        XCTAssertEqual(store.recipes.map(\.name), ["Corrected"])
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
