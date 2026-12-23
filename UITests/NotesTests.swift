#if targetEnvironment(simulator)
import XCTest

final class NotesTests: XCTestCase {
    @MainActor
    func testEditableTimeline() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-notes-fixture"]
        app.launch()
        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 15))
        filesTab.tap()
        let entry = app.descendants(matching: .any)["tool-Markdown 笔记"].firstMatch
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
