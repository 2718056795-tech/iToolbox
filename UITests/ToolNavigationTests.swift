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
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                              object: app.navigationBars["PDF 转 Word"].firstMatch)
        guard XCTWaiter.wait(for: [gone], timeout: 8) == .completed else {
            return failInteraction(in: app, name: "iToolbox-FileTools-WordNotClosed",
                                   reason: "关闭后仍停留在 Word 编辑页")
        }
        openLegacyFavorite(in: app)
    }

    @MainActor
    private func openLegacyFavorite(in app: XCUIApplication) {
        let star = menuItem(in: app, identifier: "file-favorites", label: "常用工具")
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: star)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        let bar = app.navigationBars["PDF 工具"].firstMatch
        let word = app.descendants(matching: .any)["pdf-action-word"].firstMatch
        XCTAssertFalse(bar.exists)
        XCTAssertFalse(word.exists)
        star.tap()

        // The PDF row behind this menu has the same title. Check both menu
        // identifiers before sending one tap, never the row under the menu.
        let legacy = app.buttons["favorite-pdf"].firstMatch
        let child = app.buttons["favorite-pdfWord"].firstMatch
        guard legacy.waitForExistence(timeout: 8), child.exists else {
            return failInteraction(in: app, name: "iToolbox-FileTools-PinsMissing",
                                   reason: "常用菜单缺少原有 PDF 工具或单独的转 Word 入口")
        }
        guard let point = settledPoint(legacy, in: app) else { return }
        guard legacy.frame.insetBy(dx: 2, dy: 2).contains(point.screenPoint),
              !legacy.frame.intersects(child.frame.insetBy(dx: 1, dy: 1)) else {
            return failInteraction(in: app, name: "iToolbox-FileTools-LegacyMoved",
                                   reason: "PDF 收藏菜单项移动或重叠，未发送点击")
        }
        point.tap()
        let opened = bar.waitForExistence(timeout: 10)
        let action = opened ? word.waitForExistence(timeout: 10) : word.exists
        guard opened, action, !legacy.exists else {
            let detail = "标题=\(opened)，转 Word 行=\(action)，菜单=\(legacy.exists)，Word 编辑页=\(app.navigationBars["PDF 转 Word"].firstMatch.exists)"
            return failInteraction(in: app, name: "iToolbox-FileTools-LegacyMissing",
                                   reason: "单击旧收藏后 PDF 工具未就绪。\(detail)")
        }
        keep("Legacy")
    }

    @MainActor
    func testLegacyFavoriteBeforeShowingAnySheet() {
        let app = openFiles(pins: "fromPDF,pdfWord")
        openLegacyFavorite(in: app)
    }

    @MainActor
    func testFavoritesEditorCancelRestoresTheSameMenu() {
        // Verify the fresh simulator's persistent state without NSArgumentDomain
        // overrides. The in-process menu alone cannot catch an accidental write.
        let clean = openFiles()
        XCTAssertFalse(menuItem(in: clean, identifier: "file-favorites", label: "常用工具").exists)
        clean.terminate()
        let app = openFiles(pins: "pdfWord,pdf")
        let star = menuItem(in: app, identifier: "file-favorites", label: "常用工具")
        XCTAssertTrue(star.waitForExistence(timeout: 10))
        star.tap()
        let edit = app.buttons["edit-favorites"].firstMatch
        guard settledPoint(edit, in: app) != nil else { return }
        edit.tap()
        let bar = app.navigationBars["编辑常用工具"].firstMatch
        let add = app.buttons["add-pin-copies"].firstMatch
        guard bar.waitForExistence(timeout: 10), add.waitForExistence(timeout: 8) else {
            return failInteraction(in: app, name: "iToolbox-FileTools-FavoritesEditorMissing",
                                   reason: "未打开编辑页或缺少可添加的本地副本")
        }
        guard settledPoint(add, in: app) != nil else { return }
        add.tap()
        let items = app.descendants(matching: .any)
        guard items["pinned-copies"].firstMatch.waitForExistence(timeout: 8),
              items["pinned-pdfWord"].firstMatch.exists, items["pinned-pdf"].firstMatch.exists else {
            return failInteraction(in: app, name: "iToolbox-FileTools-FavoritesDraftMissing",
                                   reason: "添加本地副本后，原收藏和新增项没有同时出现")
        }
        keep("EditFavorites")
        bar.buttons["取消"].firstMatch.tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: bar)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 8), .completed)
        guard settledPoint(star, in: app) != nil else { return }
        star.tap()
        let word = app.buttons["favorite-pdfWord"].firstMatch
        let workspace = app.buttons["favorite-pdf"].firstMatch
        guard word.waitForExistence(timeout: 8), workspace.exists,
              !app.buttons["favorite-copies"].firstMatch.exists,
              word.frame.midY < workspace.frame.midY else {
            return failInteraction(in: app, name: "iToolbox-FileTools-FavoritesCancel",
                                   reason: "取消后常用工具或次序发生变化")
        }
        app.terminate()
        let restored = openFiles()
        XCTAssertFalse(menuItem(in: restored, identifier: "file-favorites", label: "常用工具").exists,
                       "取消后，未注入收藏的独立启动不应看到临时草稿")
    }
}
#endif
