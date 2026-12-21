import XCTest

final class NavigationTests: XCTestCase {
    @MainActor
    func testTabsAdapterSettingsAndTools() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        func checkPage(_ name: String) {
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 12), "缺少页面 " + name)
        }
        func tap(_ id: String) {
            let item = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 6), "缺少入口 " + id)
            if !item.isHittable { app.swipeUp() }
            item.tap()
        }
        func goBack(_ title: String) {
            app.navigationBars[title].buttons.firstMatch.tap()
        }
        func adapter(from page: String) {
            tap("open-adapter")
            checkPage("充电头")
            goBack("充电头")
            checkPage(page)
        }

        checkPage("总览")
        adapter(from: "总览")
        tap("open-settings")
        checkPage("设置")
        app.buttons["完成"].firstMatch.tap()
        for title in ["充电", "网络", "硬件", "工具"] {
            app.tabBars.buttons[title].firstMatch.tap()
            checkPage(title)
            if title == "充电" { adapter(from: title) }
            if title == "网络" {
                // 仅检查入口和可见性，不点击查询按钮或发起网络请求。
                let query = app.buttons["query-exit"].firstMatch
                XCTAssertTrue(query.waitForExistence(timeout: 6), "缺少公网出口查询入口")
                if !query.isHittable { app.swipeUp() }
                XCTAssertTrue(query.isHittable, "公网出口查询按钮不可见")
                XCTAssertEqual(query.label, "查询公网出口")
                for removed in ["负载延迟对比", "Wi-Fi 稳定性"] {
                    XCTAssertFalse(app.descendants(matching: .any)[removed].firstMatch.exists,
                                   "网络页仍显示" + removed)
                }
            }
        }
        for title in ["无线 U 盘", "按大小压缩", "格式转换", "蓝牙扫描", "NFC 标签"] {
            tap("tool-" + title)
            checkPage(title)
            goBack(title)
            checkPage("工具")
        }
    }
}
