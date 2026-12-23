#if targetEnvironment(simulator)
import XCTest

final class OnDeviceToolsTests: XCTestCase {
    @MainActor
    func testInspectResourcesAndChangeSpeechLanguageWithoutDownloading() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        func find(_ id: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), "缺少 \(id)")
            return item
        }
        func displayed(_ item: XCUIElement) -> String {
            (item.label + (item.value as? String ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func checkStatus(_ id: String) {
            XCTAssertFalse(displayed(find(id)).isEmpty, "\(id) 没有状态")
        }
        func checkPassive() {
            // Permission prompts can belong to SpringBoard or to the host app.
            // Observe them before the next tap, without answering any dialog.
            let installation = app.descendants(matching: .any)["notes-speech-downloading"].firstMatch
            XCTAssertFalse(installation.waitForExistence(timeout: 1), "应用不应自动下载语音包")
            XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 1), "出现系统授权提示")
            XCTAssertFalse(app.alerts.firstMatch.exists, "查看资源时不应弹出确认框")
        }

        let tools = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 15))
        tools.tap()
        find("tool-Markdown 笔记").tap()
        let resources = find("notes-resources")
        XCTAssertEqual(resources.label, "本机 AI 与语音包")
        resources.tap()
        checkStatus("notes-ai-status")
        checkStatus("notes-speech-status")
        checkPassive()

        let language = find("notes-speech-language")
        if !language.isHittable { app.swipeUp() }
        XCTAssertTrue(language.isHittable && language.isEnabled)
        let original = displayed(language)
        language.tap()
        let english = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "英语")).firstMatch
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        english.tap()
        let selected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "英语", "英语"),
            object: language)
        wait(for: [selected], timeout: 6)
        XCTAssertNotEqual(displayed(language), original, "语言显示未更新")
        checkStatus("notes-speech-status")
        checkPassive()

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "iToolbox-OnDeviceTools"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        find("notes-resources-close").tap()
        let importer = find("notes-import")
        XCTAssertTrue(importer.isEnabled && importer.isHittable, "关闭资源页后应仍可选择文档")
    }
}
#endif
