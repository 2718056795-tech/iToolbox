import PDFKit
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import iToolbox

final class WorkflowContinuationTests: XCTestCase {
    // Deterministic cancellation after the first stage has been verified.
    private final class CancelAtSecondStage: Progress, @unchecked Sendable {
        private var stages = 0
        override func addChild(_ child: Progress, withPendingUnitCount units: Int64) {
            super.addChild(child, withPendingUnitCount: units)
            stages += 1
            if stages == 2 { cancel() }
        }
    }
    private var cancelAtSecondStage: Progress { CancelAtSecondStage(parent: nil, userInfo: nil) }

    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }
    private var progress: Progress { Progress(totalUnitCount: 1) }

    private func archive(_ entries: [(String, String)], in folder: URL) throws -> URL {
        let file = folder.appending(path: "Items.zip")
        try Data().write(to: file, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var zip = OfficeArchive(file: handle)
        for (path, body) in entries { try zip.add(path, body) }
        try zip.finish()
        return file
    }

    func testRetryUnzipThenZipPreservesGroupedPathsAndNestedEmptyFolders() async throws {
        let other = try DocumentDisk.directory(root.appending(path: "other"))
        let first = try archive([("A/same.txt", "a"), ("B/inner/same.txt", "b"),
                                 ("B/empty/sub/", ""), ("B/empty/sub/", "")], in: root)
        let second = try archive([("A/same.txt", "c"), ("A/same.txt", "duplicate")], in: other)
        let original = try Data(contentsOf: first)
        let intact = try Data(contentsOf: second)
        var damaged = intact
        let position = try XCTUnwrap(damaged.range(of: Data("duplicate".utf8))?.lowerBound)
        damaged[position] ^= 1
        try damaged.write(to: second)
        let recipe = Recipe(name: "Round trip", steps: [.init(tool: .unzip), .init(tool: .zip)])
        XCTAssertNil(recipe.failure)
        let folder = try DocumentDisk.directory(root.appending(path: "workflow"))
        do {
            _ = try await recipe.run([first, second], folder: folder, progress: progress)
            XCTFail("A bad last member must invalidate both archives")
        } catch let retry as Recipe.Interruption {
            XCTAssertEqual(retry.index, 0)
            XCTAssertEqual(retry.inputs, [first, second])
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
            try intact.write(to: second)
            let product = try await retry.resume(retry.step, folder: folder, progress: progress)
            XCTAssertEqual(product.files.count, 1)
            XCTAssertNil(product.archiveFolder)
            let opened = try ArchiveEngine.unpack(product.files, into: root, progress: progress)
            let tree = try XCTUnwrap(opened.archiveFolder)
            let paths = opened.files.map { $0.pathComponents.dropFirst(tree.pathComponents.count).joined(separator: "/") }
            XCTAssertEqual(paths, ["Items/A/same.txt", "Items/B/inner/same.txt",
                                   "Items (2)/A/same.txt", "Items (2)/A/same (2).txt"])
            XCTAssertEqual(try opened.files.map { try String(contentsOf: $0, encoding: .utf8) },
                           ["a", "b", "c", "duplicate"])
            let empty = tree.appending(path: "Items/B/empty/sub")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: empty.path), [])
            XCTAssertEqual(try Data(contentsOf: first), original)
            XCTAssertEqual(try Data(contentsOf: second), intact)
        }
    }

    func testZipRetryChecksSameSizeChangesAndKeepsVerifiedTreeForAnotherAttempt() async throws {
        let input = try archive([("a/x.txt", "one"), ("b/sub/x.txt", "two"), ("空/", "")], in: root)
        let batch = try ArchiveEngine.extractBatch([input], into: root, progress: progress)
        let recipe = Recipe(name: "Zip again", steps: [.init(tool: .unzip), .init(tool: .zip)])
        let checkpoint = Recipe.Interruption(recipe: recipe, index: 1, inputs: batch.product.files,
                                             earlierMiss: true, reason: "Retry", archiveTree: batch.tree)
        let folder = try DocumentDisk.directory(root.appending(path: "retry"))
        let moved = root.appending(path: "moved.zip")
        try FileManager.default.moveItem(at: input, to: moved)
        let original = try Data(contentsOf: moved)
        let missingTree = Recipe.Interruption(recipe: recipe, index: 1, inputs: batch.product.files,
                                              earlierMiss: true, reason: "Incomplete")
        do {
            _ = try await missingTree.resume(missingTree.step, folder: folder, progress: progress)
            XCTFail("Losing a checkpoint's directory information must not switch to flat compression")
        } catch let failure as Recipe.Interruption {
            XCTAssertEqual(failure.index, 1)
        }
        let last = try XCTUnwrap(checkpoint.inputs.last)
        try Data("bad".utf8).write(to: last)
        do {
            _ = try await checkpoint.resume(checkpoint.step, folder: folder, progress: progress)
            XCTFail("A changed member cannot be included even if its byte count matches")
        } catch let retry as Recipe.Interruption {
            XCTAssertEqual(retry.index, 1)
            XCTAssertEqual(retry.inputs, checkpoint.inputs)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
            try Data("two".utf8).write(to: last)
            let unlisted = last.deletingLastPathComponent().appending(path: "unlisted.txt")
            try Data([77]).write(to: unlisted, options: .withoutOverwriting)
            let product = try await retry.resume(retry.step, folder: folder, progress: progress)
            XCTAssertTrue(product.missed)
            let opened = try ArchiveEngine.unpack(product.files, into: root, progress: progress)
            let tree = try XCTUnwrap(opened.archiveFolder)
            XCTAssertEqual(opened.files.map(\.path), ["a/x.txt", "b/sub/x.txt"].map { tree.appending(path: $0).path })
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tree.appending(path: "空").path), [])
            XCTAssertEqual(try opened.files.map { try Data(contentsOf: $0) }, [Data("one".utf8), Data("two".utf8)])
            XCTAssertEqual(try checkpoint.inputs.map { try Data(contentsOf: $0) }, [Data("one".utf8), Data("two".utf8)])
            XCTAssertEqual(try Data(contentsOf: unlisted), Data([77]))
            XCTAssertEqual(try Data(contentsOf: moved), original)
        }
    }

    func testRegroupedPathsOverDepthLimitCannotSilentlyFlattenOnRetry() async throws {
        let deep = String(repeating: "d/", count: 31) + "leaf.txt"
        let input = try archive([(deep, "checked")], in: root)
        let recipe = Recipe(name: "Depth", steps: [.init(tool: .unzip), .init(tool: .zip)])
        let stage = try DocumentDisk.directory(root.appending(path: "job"))
        do {
            _ = try await recipe.run([input, input], folder: stage, progress: progress)
            XCTFail("The grouping folder would create a 33rd path component")
        } catch let checkpoint as Recipe.Interruption {
            XCTAssertEqual(checkpoint.index, 1)
            XCTAssertEqual(checkpoint.inputs.count, 2)
            do {
                _ = try await checkpoint.resume(checkpoint.step, folder: stage, progress: progress)
                XCTFail("Retry must enforce the same depth limit")
            } catch let again as Recipe.Interruption {
                XCTAssertEqual(again.index, 1)
                XCTAssertEqual(again.inputs, checkpoint.inputs)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: stage.path).count, 1)
                XCTAssertEqual(try again.inputs.map { try String(contentsOf: $0, encoding: .utf8) }, ["checked", "checked"])
            }
        }
    }

    func testInvalidParametersAreExplainedBeforeSavingOrRetrying() {
        for tool in [DocumentTool.redact, .runningTitle, .watermark, .compress, .rename, .sign] {
            let step = DocumentStep(tool: tool)
            XCTAssertNotNil(step.recipeIssue, tool.rawValue)
            XCTAssertNotNil(Recipe(name: "Test", steps: [step]).failure)
        }
        var title = DocumentStep(tool: .runningTitle)
        title.layout.footer = "Page {page}"
        XCTAssertNil(title.recipeIssue)
        title.layout.header = String(repeating: "A", count: PrintLayout.titleLimit + 1)
        XCTAssertNotNil(title.recipeIssue)
        var redact = DocumentStep(tool: .redact, text: String(repeating: "X", count: PDFRedaction.lengthLimit + 1))
        XCTAssertNotNil(redact.recipeIssue)
        redact.text = ""
        redact.redactManual = true
        XCTAssertNil(redact.recipeIssue)
        redact.redactX = 0.95
        XCTAssertNotNil(redact.recipeIssue)
        for recipe in Recipe.examples { XCTAssertNil(recipe.failure) }
    }

    func testReorderingPointsToTheProblemStepAndChecksRealOutputFormats() throws {
        let convert = DocumentStep(tool: .slides)
        let merge = DocumentStep(tool: .merge)
        var recipe = Recipe(name: "Deck", steps: [convert, merge])
        XCTAssertEqual(recipe.stepProblem?.id, merge.id)
        XCTAssertTrue(try XCTUnwrap(recipe.failure).contains(convert.tool.name))
        recipe.steps.swapAt(0, 1)
        XCTAssertNil(recipe.failure)
        XCTAssertEqual(DocumentTool.stepGroups.flatMap { $0.tools }.filter { $0 == .slides }.count, 1)
        XCTAssertEqual(convert.tool.output, UTType(filenameExtension: "pptx") ?? .data)
        XCTAssertTrue(DocumentTool.zip.acceptsOutput(of: .slides))
        XCTAssertTrue(DocumentTool.rename.acceptsOutput(of: .slides))
        XCTAssertFalse(DocumentTool.unzip.acceptsOutput(of: .slides))
        XCTAssertFalse(DocumentTool.unzip.acceptsOutput(of: .word))
        XCTAssertTrue(DocumentTool.unzip.acceptsOutput(of: .zip))
        XCTAssertTrue(DocumentTool.zip.acceptsOutput(of: .unzip))
        XCTAssertFalse(DocumentTool.pages.acceptsOutput(of: .unzip))
        for terminal in [DocumentTool.pages, .table, .rename, .store, .cards] {
            XCTAssertFalse(DocumentTool.zip.acceptsOutput(of: terminal))
        }
        let pages = DocumentStep(tool: .pages)
        recipe.steps = [pages, convert]
        XCTAssertEqual(recipe.stepProblem?.id, pages.id)
    }

    func testSignatureCannotFallBackToTextOrReplayInk() async throws {
        XCTAssertNil(DocumentStep(tool: .ink).recipeIssue)
        let legacy = try JSONDecoder().decode(DocumentStep.self, from: Data(#"{"tool":"sign","text":"fallback"}"#.utf8))
        var embedded = legacy
        embedded.ink = Data([1, 2])
        for step in [legacy, embedded] {
            let recipe = Recipe(name: "Legacy", steps: [step])
            do {
                _ = try await recipe.run([root.appending(path: "input.pdf")], folder: root, progress: progress)
                XCTFail("Signing must require separate confirmation")
            } catch let issue as DocumentIssue {
                XCTAssertEqual(issue.localizedDescription, recipe.failure)
            }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testSlidesThenRenameKeepsTheVerifiedDeckAndNotice() async throws {
        let source = root.appending(path: "input.pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 160, height: 120)).pdfData { context in
            context.beginPage()
            context.cgContext.fill(CGRect(x: 8, y: 9, width: 40, height: 60))
        }
        try data.write(to: source)
        let recipe = Recipe(name: "Slides", steps: [.init(tool: .slides), .init(tool: .rename, text: "Deck")])
        let output = try await recipe.run([source], folder: root, progress: progress)
        XCTAssertEqual(output.files.map(\.pathExtension), ["pptx"])
        XCTAssertNotNil(output.notice)
        try PDFSlideExport.verify(XCTUnwrap(output.files.first), pages: 1, progress: progress)
        XCTAssertEqual(try Data(contentsOf: source), data)
    }

    func testStandaloneRenameRejectsAMissingMemberBeforePreview() async throws {
        let source = root.appending(path: "first.txt")
        let bytes = Data("keep".utf8)
        try bytes.write(to: source)
        let recipe = Recipe(name: "Batch", steps: [.init(tool: .rename, text: "Copy")])
        do {
            _ = try await recipe.run([source, root.appending(path: "gone.txt")], folder: root, progress: progress)
            XCTFail("The entire selection must be readable")
        } catch let issue as DocumentIssue {
            XCTAssertTrue(issue.localizedDescription.contains("2"))
        }
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["first.txt"])
    }

    func testWrongInputFormatReturnsToSelectionWithoutADeadEndRetry() async throws {
        let step = DocumentStep(tool: .merge)
        let recipe = Recipe(name: "Merge", steps: [step])
        let inputs = [root.appending(path: "a.pdf"), root.appending(path: "b.txt")]
        do {
            _ = try await recipe.run(inputs, folder: root, progress: progress)
            XCTFail("Format mismatch cannot be fixed by retrying the same files")
        } catch let issue as DocumentIssue {
            XCTAssertTrue(issue.localizedDescription.contains(step.tool.name))
            XCTAssertTrue(issue.localizedDescription.contains("2"))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testCancelledSecondRunPreservesFirstPreviewAndAllowsAnotherRun() async throws {
        let source = root.appending(path: "keep.txt")
        let original = Data("content".utf8)
        try original.write(to: source)
        let recipe = Recipe(name: "Round trip", steps: [.init(tool: .zip), .init(tool: .unzip)])
        let folder = try DocumentDisk.directory(root.appending(path: "runs"))
        let first = try await recipe.run([source], folder: folder, progress: progress)
        let file = try XCTUnwrap(first.files.first)
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        let stop = cancelAtSecondStage
        do {
            _ = try await recipe.run([source], folder: folder, progress: stop)
            XCTFail("Cancelled second run produced a preview")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), before)
        let next = try await recipe.run([source], folder: folder, progress: progress)
        let nextFile = try XCTUnwrap(next.files.first)
        XCTAssertNotEqual(file, nextFile)
        for url in [source, file, nextFile] { XCTAssertEqual(try Data(contentsOf: url), original) }
    }

    func testRetryStartsAtFailedStepKeepsPrefixAndRunsRemainder() async throws {
        let source = root.appending(path: "input.png")
        let image = Imaging.canvas(CGSize(width: 300, height: 400)) { graphics in
            graphics.setFillColor(UIColor.red.cgColor)
            graphics.fill(CGRect(x: 0, y: 0, width: 140, height: 90))
        }
        let saved = try XCTUnwrap(image.pngData())
        try saved.write(to: source)
        var blank = DocumentStep(tool: .insertBlank)
        blank.layout.insertion = .after
        blank.layout.page = 23
        let recipe = Recipe(name: "Retry", steps: [.init(tool: .compose), blank, .init(tool: .split)])
        let stage = try DocumentDisk.directory(root.appending(path: "job"))
        do {
            _ = try await recipe.run([source], folder: stage, progress: progress)
            XCTFail("Page 23 must not exist in the one-page output")
        } catch let retry as Recipe.Interruption {
            XCTAssertEqual(retry.index, 1)
            XCTAssertEqual(retry.step.id, blank.id)
            let result = try XCTUnwrap(retry.inputs.first)
            XCTAssertEqual(try XCTUnwrap(PDFDocument(url: result)).pageCount, 1)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: stage.path).count, 1)
            let checkpoint = try Data(contentsOf: result)
            var corrected = retry.step
            corrected.layout.page = 1
            do {
                _ = try await retry.resume(corrected, folder: stage, progress: cancelAtSecondStage)
                XCTFail("A cancelled retry must discard its new stages")
            } catch is CancellationError {}
            let retained = retry.afterCancelledRetry(corrected)
            XCTAssertEqual(retained.step.layout.page, 1)
            XCTAssertEqual(retained.inputs, retry.inputs)
            XCTAssertEqual(retry.step.layout.page, 23)
            XCTAssertEqual(retry.afterCancelledRetry(.init(tool: .compress)).step.id, blank.id)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: stage.path).count, 1)
            XCTAssertEqual(try Data(contentsOf: result), checkpoint)
            let again = try DocumentDisk.directory(root.appending(path: "retry"))
            // The completed composer must not depend on the original path anymore.
            let moved = root.appending(path: "moved.png")
            try FileManager.default.moveItem(at: source, to: moved)
            let tracker = progress
            let product = try await retained.resume(retained.step, folder: again, progress: tracker)
            XCTAssertEqual(product.files.count, 2)
            for file in product.files { try DocumentDisk.verify(file, pages: 1) }
            XCTAssertEqual(try Data(contentsOf: moved), saved)
            XCTAssertEqual(try Data(contentsOf: result), checkpoint)
            XCTAssertEqual(recipe.steps[1].layout.page, 23)
            XCTAssertEqual(tracker.fractionCompleted, 1, accuracy: 0.001)
            do {
                _ = try await retry.resume(.init(tool: .compress), folder: again, progress: progress)
                XCTFail("An unrelated step cannot consume this checkpoint")
            } catch is DocumentIssue {}
        }
    }

    func testCancelledRecipeHasNoRetryOrOutput() async throws {
        let cancelled = progress
        cancelled.cancel()
        do {
            _ = try await Recipe.examples[0].run([root.appending(path: "a.jpg")], folder: root, progress: cancelled)
            XCTFail("Unexpected success")
        } catch is CancellationError {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testInvalidCheckpointCannotResumeAtAnUnrelatedStep() async throws {
        let step = DocumentStep(tool: .split)
        let recipe = Recipe(name: "Retry", steps: [step])
        let source = root.appending(path: "source.pdf")
        var wrongTool = step
        wrongTool.tool = .merge
        let attempts = [(-1, step), (1, step), (0, wrongTool), (0, DocumentStep(tool: .split))]
        for (index, replacement) in attempts {
            let retry = Recipe.Interruption(recipe: recipe, index: index, inputs: [source],
                                            earlierMiss: false, reason: "Invalid")
            XCTAssertNotNil(retry.errorDescription)
            do {
                _ = try await retry.resume(replacement, folder: root, progress: progress)
                XCTFail("Index, step ID and tool must all match")
            } catch is DocumentIssue {}
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testPreviousRecipesDecodeAndNewNumberingSurvivesSaveAndReopen() async throws {
        let legacy = try JSONDecoder().decode(DocumentStep.self, from: Data(#"{"tool":"word"}"#.utf8))
        XCTAssertEqual(legacy.tool, .word)
        XCTAssertNil(legacy.wordMode)
        XCTAssertEqual(legacy.sequenceStart, 1)
        XCTAssertEqual(legacy.layout, PrintLayoutSettings())
        let rename = DocumentStep(tool: .rename, text: "归档", sequenceStart: 98)
        let recipe = Recipe(name: "Rename", steps: [rename])
        let roundTrip = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertNil(roundTrip.failure)
        let step = try XCTUnwrap(roundTrip.steps.last)
        XCTAssertEqual(step.sequenceStart, 98)
        var invalid = roundTrip
        invalid.steps[0].sequenceStart = 0
        XCTAssertNotNil(invalid.failure)
        invalid.steps[0].sequenceStart = 1_000_000
        XCTAssertNotNil(invalid.failure)
        let files = try ["original.txt", "abc.csv", "plain"].map { name in
            let file = root.appending(path: name)
            try Data(name.utf8).write(to: file)
            return file
        }
        let result = try await roundTrip.run(files, folder: root, progress: progress)
        let repository = Repository(root: root.appending(path: "library"))
        let record = try await repository.publish(result.files, name: step.text, operation: "workflow",
                                                  start: step.sequenceStart)
        XCTAssertEqual(record.names, ["归档-098.txt", "归档-099.csv", "归档-100"])
        let records = try await repository.records()
        XCTAssertEqual(records.first?.names, record.names)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) },
                       try record.files.map { try Data(contentsOf: $0) })
        try await repository.remove(record)
        for file in files { XCTAssertEqual(try Data(contentsOf: file), Data(file.lastPathComponent.utf8)) }
    }
}
