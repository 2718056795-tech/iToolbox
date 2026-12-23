#if targetEnvironment(simulator)
import XCTest

final class GalleryTests: XCTestCase {
    @MainActor
    func testSelectSecondImageWithLinkFieldStillVisible() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "2", "-itb-gallery-fixture"]
        app.launch()

        func find(_ identifier: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 8), "缺少 \(identifier)")
            return item
        }

        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 12))
        filesTab.tap()
        find("tool-链接下载").tap()
        let input = find("link-input")
        let resolve = find("link-resolve")
        XCTAssertTrue(resolve.isEnabled, "预填链接未生效")
        resolve.tap()

        let first = find("link-item-1")
        let second = find("link-item-2")
        let third = find("link-item-3")
        XCTAssertTrue(input.exists && resolve.exists, "解析后应继续保留输入框和解析按钮")
        let save = find("link-photos")
        XCTAssertFalse(save.isEnabled, "图集不应默认选中")
        if !second.isHittable { app.swipeUp() }
        XCTAssertTrue(second.isHittable)
        second.tap()

        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: save)
        wait(for: [enabled], timeout: 8)
        XCTAssertTrue(first.exists && second.exists && third.exists)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "iToolbox-Gallery"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let position = second.frame.minY
        app.tabBars.buttons["工具"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["工具"].firstMatch.waitForExistence(timeout: 6))
        filesTab.tap()
        XCTAssertTrue(app.navigationBars["链接下载"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue(input.exists && save.isEnabled)
        XCTAssertEqual(second.frame.minY, position, accuracy: 1)
        XCTAssertEqual(second.value as? String, "已选")
        XCTAssertEqual(first.value as? String, "未选")
        let selectAll = find("link-select-all")
        selectAll.tap()
        XCTAssertTrue(save.isEnabled)
        selectAll.tap()
        XCTAssertFalse(save.isEnabled, "取消全选后应停用保存按钮")
        // Never launch Photos or request authorization in the simulator.
    }
}
#endif
