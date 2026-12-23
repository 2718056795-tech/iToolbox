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
        for name in ["充电", "文件", "工具"] {
            XCTAssertTrue(tabs[name].firstMatch.waitForExistence(timeout: 6), "缺少标签 " + name)
        }
        XCTAssertEqual(tabs.count, 3, "底部应保留充电、文件与工具")
        XCTAssertLessThan(tabs["充电"].firstMatch.frame.midX, tabs["文件"].firstMatch.frame.midX)
        XCTAssertLessThan(tabs["文件"].firstMatch.frame.midX, tabs["工具"].firstMatch.frame.midX)
        XCTAssertFalse(tabs["硬件"].firstMatch.exists)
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
        var positions = [String: CGFloat]()
        for title in ["文件", "工具", "充电", "工具", "充电", "文件"] {
            tabs[title].firstMatch.tap()
            checkPage(title)
            if title == "充电" {
                XCTAssertTrue(adapter.waitForExistence(timeout: 5))
                XCTAssertEqual(adapter.frame.minY, start, accuracy: 1.0, "切换标签后页面发生纵向偏移")
            } else {
                let id = title == "文件" ? "tool-链接下载" : "tool-按大小压缩"
                let top = app.descendants(matching: .any)[id].firstMatch
                XCTAssertTrue(top.waitForExistence(timeout: 6))
                if let previous = positions[title] {
                    XCTAssertEqual(top.frame.minY, previous, accuracy: 1.0, "\(title)页纵向位置改变")
                }
                positions[title] = top.frame.minY
            }
        }
        capture("FileTools")
        XCTAssertFalse(app.descendants(matching: .any)["tool-按大小压缩"].firstMatch.exists)
        var parent = "文件"
        for title in ["链接下载", "PDF 工具", "Markdown 笔记", "无线 U 盘", "按大小压缩", "格式转换", "蓝牙扫描", "NFC 标签"] {
            if title == "按大小压缩" {
                parent = "工具"
                tabs[parent].firstMatch.tap()
                checkPage(parent)
                XCTAssertFalse(app.descendants(matching: .any)["tool-链接下载"].firstMatch.exists)
                capture("Tools")
            }
            tap("tool-" + title)
            checkPage(title)
            if title == "链接下载" {
                XCTAssertTrue(app.descendants(matching: .any)["link-input"].firstMatch.waitForExistence(timeout: 4))
                XCTAssertFalse(app.buttons["link-resolve"].firstMatch.isEnabled)
                capture("Download")
            }
            if title == "PDF 工具" {
                XCTAssertTrue(app.buttons["pdf-import"].firstMatch.waitForExistence(timeout: 4))
                capture("PDFTools")
            }
            if title == "Markdown 笔记" {
                XCTAssertTrue(app.buttons["notes-import"].firstMatch.waitForExistence(timeout: 4))
                capture("Notes")
            }
            goBack(title)
            checkPage(parent)
        }
        tabs["充电"].firstMatch.tap()
        checkPage("充电")

        // An element in the scroll view can exist while covered by the floating tab bar.
        // Drag in short steps so a small screen doesn't skip over the next card.
        func reveal(_ item: XCUIElement, _ name: String, tappable: Bool = false, spaceBelow: CGFloat = 0) {
            let top = app.navigationBars["充电"].firstMatch.frame.maxY + 6
            let bottom = app.tabBars.firstMatch.frame.minY - 6
            let target = bottom - min(spaceBelow, (bottom - top) * 0.48)
            // Keep the gesture outside the chart's time slider.
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.71))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.39))
            for attempt in 0...7 {
                let frame = item.exists ? item.frame : .zero
                if !frame.isEmpty, frame.midY > top, frame.midY < target, !tappable || item.isHittable { return }
                guard attempt < 7 else { break }
                let above = !frame.isEmpty && frame.midY <= top
                (above ? upper : lower).press(forDuration: 0.08, thenDragTo: above ? lower : upper,
                                              withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            XCTFail("充电页无法显示" + name)
        }
        // VoiceOver groups the thermal heading and its live value in a single label.
        let thermal = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "系统热状态")).firstMatch
        reveal(thermal, "系统热状态")
        let comparison = app.descendants(matching: .any)["hardware-comparison"].firstMatch
        reveal(comparison, "温度与功率对比", tappable: true)
        capture("Hardware")
        comparison.tap()
        let chart = app.staticTexts.matching(NSPredicate(format: "label == %@", "五分钟同步曲线")).firstMatch
        if !chart.waitForExistence(timeout: 3) {
            // A standalone DisclosureGroup may expose only the trailing chevron as its toggle.
            comparison.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        }
        reveal(chart, "五分钟同步曲线", spaceBelow: 290)
        checkPage("充电")
        capture("HardwareComparison")
        reveal(app.staticTexts["内部温度分布"].firstMatch, "内部温度分布")
        capture("TemperatureMap")
    }
}
