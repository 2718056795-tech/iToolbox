#if targetEnvironment(simulator)
import XCTest

final class NotesTests: XCTestCase {
    @MainActor
    func testEditableTimeline() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-notes-fixture"]
        app.launch()
        let tools = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 15))
        tools.tap()
        let entry = app.descendants(matching: .any)["tool-Markdown 笔记"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        entry.tap()
        let editor = app.descendants(matching: .any)["notes-editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue((editor.value as? String)?.contains("01:26") == true)
        XCTAssertTrue(app.buttons["notes-export"].firstMatch.isEnabled)
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "iToolbox-Timeline"
        screen.lifetime = .keepAlways
        add(screen)
    }
}
#endif
