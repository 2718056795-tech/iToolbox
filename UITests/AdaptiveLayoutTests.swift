#if targetEnvironment(simulator)
import UIKit
import XCTest

final class AdaptiveLayoutTests: XCTestCase {
    @MainActor
    func testNarrowDashboardRetainsContractAndSwitchesToList() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "1", "-itb-contract-fixture", "-itb-narrow-fixture"]
        app.launch()
        let elements = app.descendants(matching: .any)
        let adapter = app.buttons["toggle-adapter"].firstMatch
        XCTAssertTrue(adapter.waitForExistence(timeout: 18) && adapter.isHittable)
        XCTAssertTrue(adapter.label.contains("USB-C") && adapter.label.contains("27 W"))
        for id in ["power-reading", "power-input", "toggle-adapter", "hardware-comparison"] {
            let frame = elements[id].firstMatch.frame
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertGreaterThanOrEqual(frame.minX, app.frame.midX - 160)
            XCTAssertLessThanOrEqual(frame.maxX, app.frame.midX + 160)
        }
        let reading = elements["power-reading"].firstMatch.frame
        let inputs = elements["power-input"].firstMatch.frame
        XCTAssertFalse(reading.insetBy(dx: 2, dy: 2).intersects(inputs))
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "iToolbox-Narrow-Charge-Synthetic"
        screen.lifetime = .keepAlways
        add(screen)
        app.tabBars.buttons["工具"].firstMatch.tap()
        let other = elements["tool-媒体转换"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 12))
        let upper = elements["tool-按大小压缩"].firstMatch.frame
        XCTAssertGreaterThanOrEqual(other.frame.minY, upper.maxY - 1)
        XCTAssertEqual(upper.minX, other.frame.minX, accuracy: 1)
    }

    @MainActor
    func testLargeTextUsesOneColumnAndKeepsControlsReachable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "2", "-UIPreferredContentSizeCategoryName",
                               UIContentSizeCategory.accessibilityLarge.rawValue, "-itb-contract-fixture"]
        app.launch()

        func find(_ id: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 30), "缺少 \(id)")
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

        let summary = find("toggle-adapter")
        XCTAssertTrue(summary.label.contains("连接方式 USB-C"))
        XCTAssertTrue(summary.label.contains("协商上限 27 W"))
        XCTAssertGreaterThan(summary.frame.height, 56)
        if !summary.isHittable { app.swipeUp() }
        XCTAssertTrue(summary.isHittable)
        capture("Charge-Synthetic")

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

    @MainActor
    func testDarkModePagesAtStandardTextSize() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "2", "-UIPreferredContentSizeCategoryName",
                               UIContentSizeCategory.large.rawValue, "-itb-contract-fixture"]
        app.launch()

        func selectTab(_ title: String) {
            let tab = app.tabBars.buttons[title].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 15) && tab.isHittable, "无法切换到\(title)")
            tab.tap()
        }

        func capture(_ name: String, title: String, control: XCUIElement) {
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "缺少页面 \(title)")
            XCTAssertTrue(control.waitForExistence(timeout: 8) && control.isHittable, "未显示\(title)页面控件")
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "iToolbox-Dark-" + name
            image.lifetime = .keepAlways
            add(image)
        }

        let elements = app.descendants(matching: .any)
        selectTab("文件")
        capture("Files", title: "文件", control: elements["tool-链接下载"].firstMatch)

        let pdf = elements["tool-PDF 工具"].firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 8))
        if !pdf.isHittable { app.swipeUp() }
        XCTAssertTrue(pdf.isHittable)
        pdf.tap()
        capture("PDFTools", title: "PDF 工具", control: app.buttons["pdf-import"].firstMatch)

        selectTab("工具")
        capture("Tools", title: "工具", control: elements["tool-按大小压缩"].firstMatch)
    }
}
#endif
