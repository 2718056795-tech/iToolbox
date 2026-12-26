#if targetEnvironment(simulator)
import XCTest

/// scripts/navigation.sh installs a test-only bundle and preauthorizes
/// add-only access on a new, subsequently deleted simulator.
final class PhotoWriteTests: XCTestCase {
    @MainActor
    func testPinResourceOriginalSavesWithPhotoKit() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-pin-fixture"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        let tab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        for id in ["tool-链接下载", "link-resolve", "link-photos"] {
            let action = item(id)
            XCTAssertTrue(action.waitForExistence(timeout: 20), id)
            if !action.isHittable { app.swipeUp() }
            XCTAssertTrue(action.isEnabled && action.isHittable, id)
            action.tap()
        }
        let saved = item("link-saved-count")
        XCTAssertTrue(saved.waitForExistence(timeout: 45))
        XCTAssertTrue(saved.label.contains("已保存 1 项到相册"), saved.label)
        XCTAssertFalse(item("link-photos").isEnabled)
    }

    @MainActor
    func testSaveSelectedImageMovieAndConvertedGIF() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-photo-fixture"]
        app.launch()

        func item(_ id: String) -> XCUIElement {
            app.descendants(matching: .any)[id].firstMatch
        }

        func tap(_ id: String) {
            let button = item(id)
            XCTAssertTrue(button.waitForExistence(timeout: 20), "未显示 \(id)")
            if !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isEnabled && button.isHittable, "不能操作 \(id)")
            button.tap()
        }

        func verifyCount(_ count: Int) {
            let feedback = item("link-saved-count")
            let ready = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND label CONTAINS %@", "已保存 \(count) 项到相册"),
                object: feedback)
            if XCTWaiter.wait(for: [ready], timeout: 45) != .completed {
                let error = item("link-message")
                let reason = error.exists ? error.label : "没有收到相册成功回调"
                XCTFail("预期保存 \(count) 项。\(reason)")
            }
        }

        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 20))
        filesTab.tap()
        tap("tool-链接下载")
        tap("link-resolve")
        tap("link-select-all")
        tap("link-photos")
        verifyCount(2)
        XCTAssertFalse(item("link-photos").isEnabled, "不得重复保存已完成的文件")
        tap("link-gif-2")
        tap("link-gif-photos-2")
        verifyCount(3)
        XCTAssertTrue(app.staticTexts["GIF 已保存"].firstMatch.exists)
        XCTAssertFalse(item("link-gif-photos-2").exists)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "iToolbox-PhotoWrite"
        image.lifetime = .keepAlways
        add(image)
    }
}
#endif
