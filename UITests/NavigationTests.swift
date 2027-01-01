import XCTest

final class NavigationTests: XCTestCase {
    @MainActor
    private func assertCollapsed(_ toggle: XCUIElement, _ link: XCUIElement,
                                 file: StaticString = #filePath, line: UInt = #line) {
        // The dashboard updates every second. On a cold simulator a query
        // for an absent element alone can spend several seconds waiting.
        let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已收起"), object: toggle)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: link)
        guard XCTWaiter.wait(for: [state, hidden], timeout: 15) == .completed else {
            #if targetEnvironment(simulator)
            let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screen.name = "iToolbox-AdapterCollapseFailure"
            screen.lifetime = .keepAlways
            add(screen)
            #endif
            XCTFail("收起失败，按钮状态 \(toggle.value as? String ?? "未知")，详情入口可见 \(link.exists)",
                    file: file, line: line)
            return
        }
    }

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
        func goBack(_ title: String, to parent: String) {
            func failBack(_ stage: String, _ reason: String) {
                #if targetEnvironment(simulator)
                failInteraction(in: app, name: "iToolbox-Back-\(title)-\(parent)-\(stage)", reason: reason)
                #else
                XCTFail(reason)
                #endif
            }
            let back = app.navigationBars[title].buttons.firstMatch
            guard back.exists, back.isEnabled, back.isHittable, !back.frame.isEmpty,
                  app.frame.contains(back.frame) else {
                return failBack("BeforeTap", "「\(title)」的返回按钮不可点按")
            }
            back.tap()
            guard app.navigationBars[parent].waitForExistence(timeout: 12) else {
                return failBack("AfterTap", "点按「\(title)」返回按钮后未出现「\(parent)」页面")
            }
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
        let adapter = app.descendants(matching: .any)["toggle-adapter"].firstMatch
        let details = app.descendants(matching: .any)["open-adapter"].firstMatch
        XCTAssertFalse(details.exists)
        tap("toggle-adapter")
        checkPage("充电")
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        capture("AdapterExpanded")
        tap("toggle-adapter")
        assertCollapsed(adapter, details)
        tap("toggle-adapter")
        tap("open-adapter")
        checkPage("充电头")
        capture("Adapter")
        goBack("充电头", to: "充电")
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        tap("toggle-adapter")
        assertCollapsed(adapter, details)
        tap("open-settings")
        checkPage("设置")
        XCTAssertFalse(app.staticTexts["首页卡片"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["系统显示"].firstMatch.exists)
        XCTAssertFalse(app.switches["锁屏与灵动岛实时活动"].firstMatch.exists)
        XCTAssertFalse(app.switches["更新桌面小组件"].firstMatch.exists)
        app.buttons["完成"].firstMatch.tap()
        checkPage("充电")

        let start = adapter.frame.minY
        var positions = [String: CGFloat]()
        for title in ["文件", "工具", "充电", "工具", "充电", "文件"] {
            tabs[title].firstMatch.tap()
            checkPage(title)
            if title == "充电" {
                XCTAssertTrue(adapter.waitForExistence(timeout: 5))
                XCTAssertEqual(adapter.frame.minY, start, accuracy: 1.0, "切换标签后页面发生纵向偏移")
            } else {
                let id = title == "文件" ? "tool-本地副本" : "tool-链接下载"
                let top = app.descendants(matching: .any)[id].firstMatch
                XCTAssertTrue(top.waitForExistence(timeout: 6))
                if let previous = positions[title] {
                    XCTAssertEqual(top.frame.minY, previous, accuracy: 1.0, "\(title)页纵向位置改变")
                }
                positions[title] = top.frame.minY
            }
        }
        capture("FileTools")
        XCTAssertFalse(app.descendants(matching: .any)["tool-链接下载"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["tool-按大小压缩"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["tool-媒体转换"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["tool-批量识字"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["tool-识别二维码与条码"].firstMatch.exists)
        var parent = "文件"
        for title in ["PDF 工具", "笔记与转写", "无线 U 盘", "多图转 PDF", "PDF 转图片",
                      "链接下载", "按大小压缩", "媒体转换", "3D 文件", "光学文件"] {
            if title == "链接下载" {
                parent = "工具"
                tabs[parent].firstMatch.tap()
                checkPage(parent)
                XCTAssertFalse(app.descendants(matching: .any)["tool-本地副本"].firstMatch.exists)
                XCTAssertFalse(app.descendants(matching: .any)["tool-无线 U 盘"].firstMatch.exists)
                XCTAssertFalse(app.descendants(matching: .any)["tool-PDF 工具"].firstMatch.exists)
                XCTAssertFalse(app.descendants(matching: .any)["tool-PDF 转图片"].firstMatch.exists)
                XCTAssertFalse(app.descendants(matching: .any)["tool-多图转 PDF"].firstMatch.exists)
                XCTAssertFalse(app.descendants(matching: .any)["tool-NFC 标签"].firstMatch.exists)
                #if targetEnvironment(simulator)
                XCTAssertFalse(app.descendants(matching: .any)["tool-蓝牙扫描"].firstMatch.exists)
                XCTAssertFalse(app.staticTexts["附近设备"].firstMatch.exists)
                #endif
                capture("Tools")
            }
            if title == "多图转 PDF" || title == "PDF 转图片" {
                XCTAssertFalse(app.descendants(matching: .any)["tool-" + title].firstMatch.exists)
                tap("tool-PDF 工具")
                checkPage("PDF 工具")
                tap(title == "多图转 PDF" ? "pdf-toPDF" : "pdf-fromPDF")
            } else {
                tap("tool-" + title)
            }
            checkPage(title)
            if title == "3D 文件" || title == "光学文件" {
                let entry = title == "3D 文件" ? "cad-open" : "optics-import"
                XCTAssertTrue(app.buttons[entry].firstMatch.waitForExistence(timeout: 8))
                XCTAssertTrue(app.buttons[entry].firstMatch.isEnabled)
                XCTAssertFalse(app.buttons["import-folder"].firstMatch.exists)
            }
            if title == "链接下载" {
                XCTAssertTrue(app.descendants(matching: .any)["link-input"].firstMatch.waitForExistence(timeout: 4))
                XCTAssertFalse(app.buttons["link-resolve"].firstMatch.isEnabled)
                capture("Download")
            }
            if title == "PDF 工具" {
                XCTAssertTrue(app.buttons["pdf-import"].firstMatch.waitForExistence(timeout: 4))
                capture("PDFTools")
            }
            if title == "多图转 PDF" || title == "PDF 转图片" {
                let toPDF = title == "多图转 PDF"
                let files = app.descendants(matching: .any)["media-files"].firstMatch
                XCTAssertTrue(files.waitForExistence(timeout: 6))
                XCTAssertEqual(files.value as? String, toPDF ? "图片" : "PDF")
                XCTAssertEqual(app.descendants(matching: .any)["media-photos"].firstMatch.exists, toPDF)
                XCTAssertFalse(app.descendants(matching: .any)["media-generate"].firstMatch.isEnabled)
                capture(toPDF ? "PhotosToPDF" : "PDFToImages")
            }
            if title == "媒体转换" {
                for job in ["多图转 PDF", "PDF 转图片"] {
                    XCTAssertFalse(app.descendants(matching: .any)["media-" + job].firstMatch.exists)
                }
                capture("MediaConversions")
                for job in ["主体抠图", "图片转 JPG", "图片转 PNG", "批量重命名图片", "视频转 GIF", "视频提取音频", "实况照片转视频", "实况照片转 GIF"] {
                    tap("media-" + job)
                    checkPage(job)
                    XCTAssertTrue(app.descendants(matching: .any)["media-photos"].firstMatch.waitForExistence(timeout: 5))
                    let files = app.descendants(matching: .any)["media-files"].firstMatch
                    XCTAssertEqual(files.exists, !job.hasPrefix("实况照片"))
                    if job == "视频转 GIF" {
                        XCTAssertEqual(files.value as? String, "视频")
                        capture("VideoGIF")
                    }
                    if job == "主体抠图" {
                        for color in ["透明", "白色", "蓝色", "红色"] {
                            let swatch = app.descendants(matching: .any)["cutout-background-" + color].firstMatch
                            XCTAssertTrue(swatch.waitForExistence(timeout: 6))
                            if !swatch.isHittable { app.swipeUp() }
                            swatch.tap()
                            XCTAssertTrue(swatch.isSelected)
                        }
                        XCTAssertFalse(app.descendants(matching: .any)["media-generate"].firstMatch.isEnabled)
                        capture("Cutout")
                    }
                    goBack(job, to: title)
                }
            }
            if title == "笔记与转写" {
                XCTAssertTrue(app.buttons["notes-import"].firstMatch.waitForExistence(timeout: 4))
                capture("Notes")
            }
            if title == "多图转 PDF" || title == "PDF 转图片" {
                goBack(title, to: "PDF 工具")
                goBack("PDF 工具", to: parent)
            } else {
                goBack(title, to: parent)
            }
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
        XCTAssertFalse(app.staticTexts["内部温度分布"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["平均放电功率估算"].firstMatch.exists)
        XCTAssertFalse(app.buttons["填写电池额定能量"].firstMatch.exists)
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testCompactChargingCardWithoutBatteryLevel() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let title = app.staticTexts["充电功率"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        let elements = app.descendants(matching: .any)
        let reading = elements["power-reading"].firstMatch
        let input = elements["power-input"].firstMatch
        let chart = elements["power-chart"].firstMatch
        let adapter = app.buttons["toggle-adapter"].firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 5))
        XCTAssertTrue(input.exists)
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["最近 5 分钟有效监测"].firstMatch.exists)
        XCTAssertTrue(adapter.waitForExistence(timeout: 5))
        XCTAssertTrue(adapter.isHittable)
        XCTAssertTrue(elements.matching(NSPredicate(format: "label CONTAINS %@", "电池温度")).firstMatch.exists)
        XCTAssertLessThan(title.frame.maxY, reading.frame.midY)
        XCTAssertLessThan(reading.frame.minY, input.frame.midY)
        XCTAssertGreaterThan(reading.frame.maxY, input.frame.midY)
        XCTAssertLessThan(reading.frame.midY, chart.frame.midY)
        XCTAssertLessThan(chart.frame.midY, adapter.frame.minY)
        XCTAssertLessThan(adapter.frame.maxY, app.tabBars.firstMatch.frame.minY, "充电头卡片应完整显示在首屏")
        XCTAssertFalse(elements["battery-source"].firstMatch.exists)
        XCTAssertFalse(elements["battery-explanation"].firstMatch.exists)
        // Limit the check to app content. The system status bar may display its own percentage.
        let battery = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@",
                                  "电量", "%", "％")
        XCTAssertFalse(app.scrollViews.descendants(matching: .any).matching(battery).firstMatch.exists)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "iToolbox-ChargeCompact"
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func testDashboardDistinguishesLiveInputAndAnonymousContract() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "2", "-itb-contract-fixture"]
        app.launch()
        let adapter = app.buttons["toggle-adapter"].firstMatch
        XCTAssertTrue(adapter.waitForExistence(timeout: 18))
        XCTAssertTrue(adapter.isHittable)
        XCTAssertEqual(adapter.value as? String, "已收起")
        XCTAssertTrue(adapter.label.contains("充电头识别"))
        XCTAssertTrue(adapter.label.contains("连接方式 USB-C"))
        XCTAssertTrue(adapter.label.contains("协商档位 9 V × 3 A"))
        XCTAssertTrue(adapter.label.contains("协商上限 27 W"))
        XCTAssertFalse(adapter.label.contains("未识别"))
        XCTAssertFalse(adapter.label.contains("—"))
        XCTAssertGreaterThanOrEqual(adapter.frame.height, 44)
        XCTAssertLessThanOrEqual(adapter.frame.height, 56)
        let elements = app.descendants(matching: .any)
        XCTAssertEqual(elements["power-reading"].firstMatch.label, "8.2 瓦")
        let live = elements["power-input"].firstMatch.value as? String
        XCTAssertEqual(live, "电压 8.85 伏，电流 0.92 安")
        XCTAssertLessThan(elements["power-chart"].firstMatch.frame.midY, adapter.frame.minY)
        XCTAssertLessThan(adapter.frame.maxY, elements["hardware-comparison"].firstMatch.frame.minY)
        for text in ["本次监测", "平均输入", "峰值输入", "输入能量"] {
            XCTAssertTrue(elements.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists)
        }
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "iToolbox-ChargeDashboard-Synthetic"
        image.lifetime = .keepAlways
        add(image)
        adapter.tap()
        let details = elements["open-adapter"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertEqual(adapter.value as? String, "已展开")
        adapter.tap()
        assertCollapsed(adapter, details)
    }

    @MainActor
    func testAdapterExpandsInlineAndRetainsStateAcrossTabs() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "1", "-itb-adapter-fixture"]
        app.launch()
        let toggle = app.buttons["toggle-adapter"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "已收起")
        let readings = app.descendants(matching: .any)
        XCTAssertEqual(readings["power-reading"].firstMatch.label, "8.2 瓦")
        XCTAssertLessThan(readings["power-chart"].firstMatch.frame.midY, toggle.frame.minY)
        XCTAssertTrue(toggle.label.contains("USB-C 模拟充电器"))
        XCTAssertTrue(toggle.label.contains("连接方式 USB-C"))
        XCTAssertTrue(toggle.label.contains("协商档位 9 V × 3 A"))
        XCTAssertTrue(toggle.label.contains("协商上限 27 W"))
        XCTAssertFalse(toggle.label.contains("ITB-DEMO-ONLY"))
        XCTAssertLessThanOrEqual(toggle.frame.height, 56)
        let summary = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        summary.name = "iToolbox-AdapterCompact-Synthetic"
        summary.lifetime = .keepAlways
        add(summary)
        toggle.tap()
        let link = app.descendants(matching: .any)["open-adapter"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 6))
        XCTAssertTrue(app.navigationBars["充电"].exists)
        for (name, value) in [("名称", "USB-C 模拟充电器"), ("制造商", "模拟数据"),
                              ("型号", "ITB-Test"), ("序列号", "ITB-DEMO-ONLY"),
                              ("功率等级", "2"),
                              ("协商档位", "9.0 V × 3.00 A"), ("连接方式", "USB-C")] {
            let row = app.descendants(matching: .any).matching(NSPredicate(format:
                "identifier != 'toggle-adapter' AND label CONTAINS %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                name, value, value)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 4), "握手信息未显示" + name)
        }
        let redundantSource = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "来源")).firstMatch
        XCTAssertFalse(redundantSource.exists)
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.75))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.36))
        lower.press(forDuration: 0.08, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.25)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "iToolbox-AdapterHandshake-Synthetic"
        image.lifetime = .keepAlways
        add(image)
        app.tabBars.buttons["文件"].firstMatch.tap()
        app.tabBars.buttons["充电"].firstMatch.tap()
        XCTAssertTrue(link.waitForExistence(timeout: 6))
        if !toggle.isHittable { app.swipeDown() }
        toggle.tap()
        assertCollapsed(toggle, link)
    }
    #endif
}
