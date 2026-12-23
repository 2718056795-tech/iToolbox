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
        func capture(_ name: String) {
            #if targetEnvironment(simulator)
            let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screen.name = "iToolbox-" + name
            screen.lifetime = .keepAlways
            add(screen)
            #endif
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
        checkPage("充电")
        let tabs = app.tabBars.buttons
        for name in ["充电", "硬件", "工具"] {
            XCTAssertTrue(tabs[name].firstMatch.waitForExistence(timeout: 6), "缺少标签 " + name)
        }
        XCTAssertFalse(tabs["总览"].firstMatch.exists)
        XCTAssertFalse(tabs["网络"].firstMatch.exists)
        capture("Charge")
        tap("open-adapter")
        checkPage("充电头")
        capture("Adapter")
        goBack("充电头")
        checkPage("充电")
        tap("open-settings")
        checkPage("设置")
        XCTAssertFalse(app.staticTexts["首页卡片"].firstMatch.exists)
        app.buttons["完成"].firstMatch.tap()
        checkPage("充电")

        let adapter = app.descendants(matching: .any)["open-adapter"].firstMatch
        let start = adapter.frame.minY
        for title in ["硬件", "工具", "充电", "硬件", "工具"] {
            tabs[title].firstMatch.tap()
            checkPage(title)
            if title == "充电" {
                XCTAssertTrue(adapter.waitForExistence(timeout: 5))
                XCTAssertEqual(adapter.frame.minY, start, accuracy: 1.0, "切换标签后页面发生纵向偏移")
            }
        }
        capture("Tools")
        for title in ["链接下载", "无线 U 盘", "按大小压缩", "格式转换", "蓝牙扫描", "NFC 标签"] {
            tap("tool-" + title)
            checkPage(title)
            if title == "链接下载" {
                XCTAssertTrue(app.descendants(matching: .any)["link-input"].firstMatch.waitForExistence(timeout: 4))
                XCTAssertFalse(app.buttons["link-resolve"].firstMatch.isEnabled)
                capture("Download")
            }
            goBack(title)
            checkPage("工具")
        }
        tabs["硬件"].firstMatch.tap()
        checkPage("硬件")
        capture("Hardware")
    }
}
