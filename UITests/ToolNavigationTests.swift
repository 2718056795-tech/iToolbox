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
        guard app.navigationBars["PDF 转 Word"].firstMatch.waitForExistence(timeout: 12),
              all["document-files"].firstMatch.waitForExistence(timeout: 8),
              all["document-folder"].firstMatch.exists, !all["pdf-action-word"].firstMatch.exists else {
            return failInteraction(in: app, name: "iToolbox-FileTools-WordMissing",
                                   reason: "点按后未直接进入含文件和文件夹入口的 Word 编辑页")
        }
        let browse = app.buttons["document-files"].firstMatch
        let filter = app.buttons["document-folder"].firstMatch
        for (button, title) in [(browse, "选择 PDF"), (filter, "按文件夹筛选")] {
            XCTAssertTrue(button.label.contains(title), button.label)
            XCTAssertGreaterThan(button.frame.width, 70, "导入标题不应缩成单独图标")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertLessThan(button.frame.height, 90, "标准字号下入口应为紧凑单行")
        }
        XCTAssertFalse(browse.frame.intersects(filter.frame))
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
        let editor = app.buttons.matching(NSPredicate(format:
            "identifier == %@ OR (label == %@ AND identifier != %@)",
            "favorite-pdfWord", "PDF 转 Word", "tool-PDF 转 Word")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        guard settledPoint(editor, in: app) != nil else { return }
        keep("Favorites")
        // Use the menu button's own activation point, not a coordinate
        // resolved before the screenshot. Keep exactly one tap per entry.
        editor.tap()
        checkEditor(app)
        keep("WordFromFavorite")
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
        guard settledPoint(legacy, in: app) != nil else { return }
        legacy.tap()
        XCTAssertTrue(app.navigationBars["PDF 工具"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["pdf-action-word"].firstMatch.waitForExistence(timeout: 10))
        keep("Legacy")
    }
}
#endif
