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
        find("notes-new-text").tap()
        let editor = find("notes-editor")
        let generate = find("notes-generate-summary")
        XCTAssertFalse(generate.isEnabled)
        editor.tap()
        let original = "We agreed to deliver on Friday."
        editor.typeText(original)
        let close = app.buttons["收起"].firstMatch
        if close.exists && close.isHittable { close.tap() }
        XCTAssertEqual(try XCTUnwrap(editor.value as? String), original)
        if !generate.isHittable { app.swipeUp() }
        XCTAssertTrue(generate.isHittable && generate.isEnabled)
        generate.tap()
        let expected = "## 原文要点\n\n- " + original + "\n\n---\n\n" + original
        let result = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: editor)
        wait(for: [result], timeout: 15)
        XCTAssertFalse(app.segmentedControls.buttons["字幕 SRT"].firstMatch.exists)
        let format = app.segmentedControls.buttons["纯文本 TXT"].firstMatch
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
