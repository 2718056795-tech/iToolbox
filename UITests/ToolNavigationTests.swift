#if targetEnvironment(simulator)
import XCTest

/// FileToolsView is hosted inside the tab's scroll view. Exercise the actual
/// search drawer, toolbar menu and destination presentation on a phone.
final class ToolNavigationTests: XCTestCase {
    @MainActor
    private func openFiles(pins: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        // Argument-domain defaults apply to this process only. Keep both new
        // and legacy keys, including duplicates, as on an upgraded install.
        if let pins { app.launchArguments += ["-document.pinned", pins] }
        app.launch()
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        files.tap()
        XCTAssertTrue(app.descendants(matching: .any)["tool-PDF 工具"].firstMatch.waitForExistence(timeout: 12))
        return app
    }

    @MainActor
    private func keep(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "iToolbox-FileTools-" + name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    private func checkEditor(_ app: XCUIApplication) {
        let all = app.descendants(matching: .any)
        XCTAssertTrue(app.navigationBars["PDF 转 Word"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(all["document-files"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(all["document-folder"].firstMatch.exists)
        XCTAssertFalse(all["pdf-action-word"].firstMatch.exists)
    }

    @MainActor
    func testDOCXSearchOpensTheWordEditorDirectly() {
        let app = openFiles()
        let query = app.searchFields.firstMatch
        revealDocumentItem(query, in: app, towardTop: true)
        query.tap()
        query.typeText("DOCX")
        let all = app.descendants(matching: .any)
        let result = all["tool-PDF 转 Word"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertFalse(all["tool-PDF 工具"].firstMatch.exists)
        XCTAssertFalse(all["tool-提取表格"].firstMatch.exists)
        XCTAssertFalse(all["tool-工作流"].firstMatch.exists)
        keep("Search")
        result.tap()
        checkEditor(app)
        keep("Word")
    }

    @MainActor
    func testLegacyAndChildPinsRemainDistinctAndOpenTheRightDestinations() {
        let app = openFiles(pins: "toPDF,fromPDF,word,pdfWord,pdfWord")
        let star = menuItem(in: app, identifier: "file-favorites", label: "常用工具")
        XCTAssertTrue(star.waitForExistence(timeout: 10))
        star.tap()
        let editor = menuItem(in: app, identifier: "favorite-pdfWord", label: "PDF 转 Word")
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        keep("Favorites")
        editor.tap()
        checkEditor(app)
        let close = app.navigationBars["PDF 转 Word"].buttons["关闭"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        close.tap()
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: star)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        star.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        // The file row behind the menu can have the same label. Require
        // the visible favorite, never a tap on the background row.
        let legacy = app.buttons.matching(NSPredicate(format:
            "identifier == %@ OR (label == %@ AND identifier != %@)",
            "favorite-pdf", "PDF 工具", "tool-PDF 工具")).firstMatch
        XCTAssertTrue(legacy.waitForExistence(timeout: 8))
        legacy.tap()
        XCTAssertTrue(app.navigationBars["PDF 工具"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["pdf-action-word"].firstMatch.waitForExistence(timeout: 10))
        keep("Legacy")
    }
}
#endif
