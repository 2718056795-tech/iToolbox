#if targetEnvironment(simulator)
import UIKit
import XCTest

final class AdaptiveLayoutTests: XCTestCase {
    @MainActor
    func testNotesOpeningSettingPersistsAndRestoresConfirmation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        let controls = app.descendants(matching: .any)
        func tap(_ element: XCUIElement) {
            let ready = NSPredicate(format: "exists == true AND isHittable == true AND isEnabled == true")
            wait(for: [XCTNSPredicateExpectation(predicate: ready, object: element)], timeout: 12)
            element.tap()
        }
        func setMode(_ mode: String) {
            tap(app.buttons["open-settings"].firstMatch)
            let picker = controls["notes-opening-mode"].firstMatch
            tap(picker)
            tap(app.buttons[mode].firstMatch)
            let selected = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", mode, mode)
            wait(for: [XCTNSPredicateExpectation(predicate: selected, object: picker)], timeout: 8)
            tap(app.buttons["完成"].firstMatch)
            XCTAssertTrue(app.tabBars.buttons["文件"].firstMatch.waitForExistence(timeout: 10))
        }
        func verifyAfterRelaunch(_ needsConfirmation: Bool) {
            app.terminate()
            app.launch()
            tap(app.tabBars.buttons["文件"].firstMatch)
            let notes = controls["tool-笔记与转写"].firstMatch
            XCTAssertTrue(notes.waitForExistence(timeout: 12))
            if !notes.isHittable { app.swipeUp() }
            tap(notes)
            XCTAssertTrue(controls["notes-import"].firstMatch.waitForExistence(timeout: 12))
            let hint = controls["notes-confirm-open"].firstMatch
            if needsConfirmation {
                XCTAssertTrue(hint.waitForExistence(timeout: 8) && hint.label.contains("打开"))
            } else {
                XCTAssertFalse(hint.exists)
            }
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = needsConfirmation ? "iToolbox-Notes-Confirm" : "iToolbox-Notes-Tap"
            shot.lifetime = .keepAlways
            add(shot)
        }
        // The layout suite runs on a different phone from the Files suite.
        // Persist both choices through Settings without any launch override.
        app.launch()
        setMode("轻点即打开")
        verifyAfterRelaunch(false)
        app.terminate()
        app.launch()
        setMode("选中后确认")
        verifyAfterRelaunch(true)
    }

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

        for (tab, first, second) in [("工具", "按大小压缩", "媒体转换"), ("文件", "本地副本", "无线 U 盘")] {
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
        for (tab, tool, primary) in [("文件", "提取表格", "table-import"), ("工具", "批量识字", "ocr-photos")] {
            let bar = app.tabBars.buttons[tab].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 15))
            bar.tap()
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

    // Check the actual pixels. A passing palette test can't catch a button
    // that accidentally inherits a lighter link tint through a sheet.
    @MainActor
    private func assertReadableButton(_ button: XCUIElement) {
        guard let image = button.screenshot().image.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return XCTFail("未获得按钮截图")
        }
        let width = image.width, height = image.height
        let stride = width * 4
        guard width > 12, height > 12,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: stride, space: space,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                          CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return XCTFail("无法读取按钮色彩") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let linear = (0...255).map { index -> Double in
            let v = Double(index) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        // Ignore the capsule edge and glass behind it. Measure typical
        // background and bright glyph interiors, ignoring isolated highlights.
        var values: [Double] = []
        for y in (height / 4)..<(height * 3 / 4) {
            for x in (width / 5)..<(width * 4 / 5) {
                let i = y * stride + 4 * x
                let red = linear[Int(bytes[i])]
                let green = linear[Int(bytes[i + 1])]
                let blue = linear[Int(bytes[i + 2])]
                values.append(0.2126 * red + 0.7152 * green + 0.0722 * blue)
            }
        }
        values.sort()
        let ratio = (values[values.count * 99 / 100] + 0.05) / (values[values.count / 2] + 0.05)
        print("Rendered button contrast", button.identifier, ratio)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, button.identifier)
    }

    @MainActor
    func testDarkPDFShareButton() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "2", "-itb-pdf-fixture"]
        app.launch()
        let tab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let controls = app.descendants(matching: .any)
        let pdf = controls["tool-PDF 工具"].firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 10))
        pdf.tap()
        XCTAssertTrue(controls["pdf-page-2"].firstMatch.waitForExistence(timeout: 30))
        let export = controls["pdf-export"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 10) && export.isEnabled)
        export.tap()
        let share = controls["pdf-share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 35) && share.isHittable && share.isEnabled)
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "iToolbox-Dark-Share"
        screen.lifetime = .keepAlways
        add(screen)
        assertReadableButton(share)
    }

    @MainActor
    func testDarkModePagesAtStandardTextSize() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "2", "-UIPreferredContentSizeCategoryName",
                               UIContentSizeCategory.large.rawValue, "-itb-contract-fixture", "-itb-hosted-filter"]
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
        capture("Files", title: "文件", control: elements["tool-本地副本"].firstMatch)

        let pdf = elements["tool-PDF 工具"].firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 8))
        if !pdf.isHittable { app.swipeUp() }
        XCTAssertTrue(pdf.isHittable)
        pdf.tap()
        capture("PDFTools", title: "PDF 工具", control: app.buttons["pdf-import"].firstMatch)

        XCTAssertTrue(elements["import-folder"].firstMatch.exists)
        XCTAssertFalse(elements["import-direct"].firstMatch.exists)
        assertReadableButton(app.buttons["pdf-import"].firstMatch)
        selectTab("工具")
        capture("Tools", title: "工具", control: elements["tool-链接下载"].firstMatch)
    }
}
#endif
