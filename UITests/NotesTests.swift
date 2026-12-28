#if targetEnvironment(simulator)
import XCTest

final class NotesTests: XCTestCase {
    @MainActor
    func testTypePlainTextAndSummarizeWithoutAppleIntelligence() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Type ASCII on an English keyboard. This path does not inject a note.
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-itb-ineligible-fixture"]
        app.launch()
        func find(_ id: String) -> XCUIElement {
            let control = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 12), "未显示 " + id)
            return control
        }
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        files.tap()
        find("tool-笔记与转写").tap()
        let documents = app.buttons["文档"].firstMatch
        let subtitles = app.buttons["字幕"].firstMatch
        XCTAssertTrue(documents.waitForExistence(timeout: 12))
        XCTAssertTrue(documents.isHittable && subtitles.isHittable)
        XCTAssertTrue(documents.isSelected)
        // The system segmented control commits the new choice when the drag
        // ends on the destination segment. A short lift can leave 文档 selected.
        guard let from = settledPoint(documents, in: app), let to = settledPoint(subtitles, in: app) else { return }
        XCTAssertGreaterThan(to.screenPoint.x, from.screenPoint.x)
        from.press(forDuration: 0.2, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.45)
        guard app.buttons["选择字幕"].firstMatch.waitForExistence(timeout: 10),
              subtitles.isSelected, !documents.isSelected else {
            return failInteraction(in: app, name: "iToolbox-Notes-DragFailed",
                                   reason: "一次拖动后字幕选中状态与导入入口不一致")
        }
        let switched = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        switched.name = "iToolbox-Notes-AfterDrag"
        switched.lifetime = .keepAlways
        add(switched)
        guard let back = settledPoint(documents, in: app) else { return }
        back.tap()
        let newText = app.descendants(matching: .any)["notes-new-text"].firstMatch
        guard newText.waitForExistence(timeout: 12), documents.isSelected, !subtitles.isSelected else {
            return failInteraction(in: app, name: "iToolbox-Notes-ReturnFailed",
                                   reason: "单击返回文档后，文档选中状态与文字输入入口不一致")
        }
        let returned = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        returned.name = "iToolbox-Notes-ReturnedToDocument"
        returned.lifetime = .keepAlways
        add(returned)
        newText.tap()
        let editor = find("notes-editor")
        let generate = find("notes-generate-summary")
        XCTAssertFalse(generate.isEnabled)
        editor.tap()
        let original = "We agreed to deliver on Friday."
        enter(original, into: editor, app: app)
        let close = app.buttons["收起"].firstMatch
        if close.exists && close.isHittable { close.tap() }
        XCTAssertEqual(try XCTUnwrap(editor.value as? String), original)
        if !generate.isHittable { app.swipeUp() }
        XCTAssertTrue(generate.isHittable && generate.isEnabled)
        generate.tap()
        let expected = "## 原文要点\n\n- " + original + "\n\n---\n\n" + original
        let result = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: editor)
        wait(for: [result], timeout: 15)
        XCTAssertFalse(app.buttons["字幕 SRT"].firstMatch.exists)
        let format = app.buttons["纯文本 TXT"].firstMatch
        XCTAssertTrue(format.waitForExistence(timeout: 8))
        if !format.isHittable { app.swipeUp() }
        format.tap()
        let export = find("notes-export")
        XCTAssertEqual(export.label, "导出 TXT")
        if !export.isHittable { app.swipeUp() }
        export.tap()
        let actions = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@",
            "文字笔记.txt", "Save to Files", "Copy"))
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 25))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iToolbox-PlainTextShare"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Simulator typing can stop mid-sentence. Re-enter the same full sentence
    /// until the editor value matches. The expected text is not shortened.
    @MainActor
    private func enter(_ sentence: String, into editor: XCUIElement, app: XCUIApplication) {
        for _ in 0..<3 {
            if (editor.value as? String) == sentence { return }
            editor.tap()
            if let current = editor.value as? String, !current.isEmpty, current != sentence {
                editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
            }
            editor.typeText(sentence)
            let matched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", sentence), object: editor)
            if XCTWaiter.wait(for: [matched], timeout: 4) == .completed { return }
        }
    }

    @MainActor
    func testTimelineMindMapFoldsWithoutChangingNotesAndSharesOPML() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-notes-fixture"]
        app.launch()
        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        files.tap()
        func control(_ id: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 12), "缺少 " + id)
            return item
        }
        // A swipe in the middle can scroll the editor or skip past the
        // root after unfolding. Drag in the margin of the outer scroll view.
        func reveal(_ id: String) -> XCUIElement {
            let item = control(id)
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.72))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.43))
            for _ in 0..<6 {
                if item.isHittable { return item }
                let above = !item.frame.isEmpty && item.frame.midY < app.frame.midY
                (above ? upper : lower).press(forDuration: 0.08, thenDragTo: above ? lower : upper,
                                              withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            XCTAssertTrue(item.isHittable, "\(id) at \(item.frame) in \(app.frame)")
            return item
        }
        func tap(_ id: String) { reveal(id).tap() }
        tap("tool-笔记与转写")
        let original = try XCTUnwrap(control("notes-editor").value as? String)
        tap("notes-mind-map")
        let root = control("mind-map-node-0")
        XCTAssertEqual(root.label, "海边散步")
        let section = control("mind-map-node-1")
        XCTAssertEqual(section.label, "时间轴")
        tap("mind-map-toggle-0")
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: section)
        wait(for: [hidden], timeout: 8)
        tap("mind-map-toggle-0")
        XCTAssertTrue(section.waitForExistence(timeout: 8))
        XCTAssertEqual(control("notes-editor").value as? String, original)
        _ = reveal("mind-map-opml")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iToolbox-MindMap"
        shot.lifetime = .keepAlways
        add(shot)
        tap("mind-map-opml")
        let share = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@ OR label == %@ OR label == %@",
            "导图_海边散步.opml", "存储到", "Save to Files", "拷贝", "Copy"))
        XCTAssertTrue(share.firstMatch.waitForExistence(timeout: 25))
    }

    @MainActor
    func testEditableTimeline() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-notes-fixture"]
        app.launch()
        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 15))
        filesTab.tap()
        let entry = app.descendants(matching: .any)["tool-笔记与转写"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        entry.tap()
        let editor = app.descendants(matching: .any)["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue((editor.value as? String)?.contains("01:26") == true)
        let export = app.buttons["notes-export"].firstMatch
        XCTAssertTrue(export.isEnabled)
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "iToolbox-Timeline"
        screen.lifetime = .keepAlways
        add(screen)
        if !export.isHittable { app.swipeUp() }
        export.tap()
        // Confirm that the system activity sheet has actually opened. Do
        // not select a share destination or deliver the file to anyone.
        let actions = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@ OR label == %@ OR label == %@",
            "海边散步.md", "存储到", "Save to Files", "拷贝", "Copy"))
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 20), "导出后未显示系统分享面板")
        let result = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        result.name = "iToolbox-Notes-Export"
        result.lifetime = .keepAlways
        add(result)
    }
}
#endif
