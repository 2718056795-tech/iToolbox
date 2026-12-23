#if targetEnvironment(simulator)
import XCTest

final class FilteredImportTests: XCTestCase {
    @MainActor
    func testPasteAFileWithoutOpeningThePicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-paste-fixture"]
        app.launch()
        let tools = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 15))
        tools.tap()
        let entry = app.descendants(matching: .any)["tool-PDF 工具"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let page = app.descendants(matching: .any)["pdf-page-2"].firstMatch
        XCTAssertFalse(page.exists)
        let paste = app.descendants(matching: .any)["import-paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 10))
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"),
                                             object: paste)], timeout: 10)
        if !paste.isHittable { app.swipeUp() }
        capture("Paste")
        paste.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 15), "粘贴两页 PDF 后应展示第二页")
        XCTAssertFalse(app.descendants(matching: .any)["import-error"].firstMatch.exists)
        capture("Pasted")
    }

    @MainActor
    func testImportValidPDFAlongsideBrokenFile() {
        let app = openFolder(in: "PDF 工具")
        let broken = row("ITBPickerBroken.pdf", in: app)
        let pages = row("ITBPickerPages.pdf", in: app)
        XCTAssertTrue(broken.waitForExistence(timeout: 10))
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
        for filename in ["ITBPickerText.txt", "ITBPickerWord.docx", "ITBPickerWrong.png"] {
            XCTAssertFalse(row(filename, in: app).exists, "PDF 筛选不应包含 \(filename)")
        }
        broken.tap()
        pages.tap()
        let submit = app.buttons["导入已选的 2 项"].firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        capture("PDF-Selected")
        submit.tap()

        let page = app.descendants(matching: .any)["pdf-page-2"].firstMatch
        let error = app.descendants(matching: .any)["import-error"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15), "损坏的 PDF 不应阻止正常文件导入")
        XCTAssertTrue(error.waitForExistence(timeout: 5), "应显示损坏文件的错误信息")
        XCTAssertTrue(page.exists && error.exists)
        capture("PDF-Partial")
    }

    @MainActor
    func testMarkdownFolderShowsDocumentsAndReadsWord() {
        let app = openFolder(in: "Markdown 笔记")
        let word = row("ITBPickerWord.docx", in: app)
        XCTAssertTrue(word.waitForExistence(timeout: 10))
        XCTAssertTrue(row("ITBPickerPages.pdf", in: app).exists)
        XCTAssertTrue(row("ITBPickerText.txt", in: app).exists)
        XCTAssertFalse(row("ITBPickerWrong.png", in: app).exists)
        capture("Notes-Documents")
        word.tap()

        let editor = app.descendants(matching: .any)["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        XCTAssertTrue((editor.value as? String)?.contains("ITBWORDPROOF") == true)
        capture("Notes-Word")
    }

    @MainActor
    private func openFolder(in tool: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-folder-fixture"]
        app.launch()
        let tools = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 15))
        tools.tap()
        for id in ["tool-" + tool, "import-folder"] {
            let button = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), "找不到 \(id)")
            if !button.isHittable { app.swipeUp() }
            button.tap()
        }
        return app
    }

    @MainActor
    private func row(_ filename: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", filename)).firstMatch
    }

    @MainActor
    private func capture(_ stage: String) {
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "iToolbox-FilteredFiles-" + stage
        screen.lifetime = .keepAlways
        add(screen)
    }
}
#endif
