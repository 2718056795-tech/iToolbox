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
        func adapter(from page: String) {
            tap("open-adapter")
            checkPage("充电头")
            if page == "总览" { capture("Adapter") }
            goBack("充电头")
            checkPage(page)
        }

        checkPage("总览")
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs["总览"].firstMatch.waitForExistence(timeout: 6), "缺少总览标签")
        XCTAssertFalse(tabs["网络"].firstMatch.exists, "仍显示网络标签")
        capture("Home")
        adapter(from: "总览")
        tap("open-settings")
        checkPage("设置")
        app.buttons["完成"].firstMatch.tap()
        for title in ["充电", "硬件", "工具"] {
            tabs[title].firstMatch.tap()
            checkPage(title)
            if title == "充电" { adapter(from: title) }
            if title == "硬件" { capture("Hardware") }
            if title == "工具" { capture("Tools") }
        }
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
    }
}
