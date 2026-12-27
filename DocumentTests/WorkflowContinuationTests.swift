import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class WorkflowContinuationTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }
    private var progress: Progress { Progress(totalUnitCount: 1) }

    func testInvalidParametersAreExplainedBeforeSavingOrRetrying() {
        for tool in [DocumentTool.redact, .runningTitle, .watermark, .compress, .rename] {
            let step = DocumentStep(tool: tool)
            XCTAssertNotNil(step.recipeIssue, tool.rawValue)
            XCTAssertNotNil(Recipe(name: "Test", steps: [step]).failure)
        }
        var title = DocumentStep(tool: .runningTitle)
        title.layout.footer = "Page {page}"
        XCTAssertNil(title.recipeIssue)
        title.layout.header = String(repeating: "A", count: PrintLayout.titleLimit + 1)
        XCTAssertNotNil(title.recipeIssue)
        for recipe in Recipe.examples { XCTAssertNil(recipe.failure) }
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
            let again = try DocumentDisk.directory(root.appending(path: "retry"))
            // The completed composer must not depend on the original path anymore.
            let moved = root.appending(path: "moved.png")
            try FileManager.default.moveItem(at: source, to: moved)
            let tracker = progress
            let product = try await retry.resume(corrected, folder: again, progress: tracker)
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
