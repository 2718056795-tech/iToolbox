#if targetEnvironment(simulator)
import UIKit
import XCTest

final class AdaptiveLayoutTests: XCTestCase {
    @MainActor
    func testLargeTextUsesOneColumnAndKeepsControlsReachable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "2", "-UIPreferredContentSizeCategoryName",
                               UIContentSizeCategory.accessibilityLarge.rawValue]
        app.launch()

        func find(_ id: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 12), "缺少 \(id)")
            XCTAssertGreaterThanOrEqual(item.frame.height, 44, "触控范围过小 \(id)")
            XCTAssertGreaterThanOrEqual(item.frame.minX, 0)
            XCTAssertLessThanOrEqual(item.frame.maxX, app.frame.maxX)
            return item
        }

        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "iToolbox-Large-" + name
            image.lifetime = .keepAlways
            add(image)
        }

        for (tab, first, second) in [("工具", "按大小压缩", "媒体转换"), ("文件", "链接下载", "无线 U 盘")] {
            let bar = app.tabBars.buttons[tab].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 15))
            bar.tap()
            let upper = find("tool-" + first).frame
            let lower = find("tool-" + second).frame
            XCTAssertGreaterThanOrEqual(lower.minY, upper.maxY - 1)
            XCTAssertEqual(lower.minX, upper.minX, accuracy: 1)
            XCTAssertGreaterThan(upper.width, app.frame.width * 0.7)
            capture(tab)
        }
        let notes = find("tool-笔记与转写")
        if !notes.isHittable { app.swipeUp() }
        XCTAssertTrue(notes.isHittable)
        notes.tap()
        let choose = find("notes-import")
        if !choose.isHittable { app.swipeUp() }
        XCTAssertTrue(choose.isHittable)
        capture("Docs")

        app.navigationBars["笔记与转写"].buttons.firstMatch.tap()
        for (tool, primary) in [("批量识字", "ocr-photos"), ("提取表格", "table-import")] {
            let entry = find("tool-" + tool)
            for _ in 0..<4 where !entry.isHittable { app.swipeUp() }
            XCTAssertTrue(entry.isHittable)
            entry.tap()
            let button = find(primary)
            if !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isEnabled && button.isHittable)
            capture(tool)
            app.navigationBars[tool].buttons.firstMatch.tap()
        }
    }
}
#endif
