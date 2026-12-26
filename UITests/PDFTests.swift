#if targetEnvironment(simulator)
import XCTest

extension XCTestCase {
    @MainActor
    func choosePDFExport(in app: XCUIApplication, identifier: String, label: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        let started = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == %@ OR identifier == %@ OR label == %@",
            "pdf-export-progress", "pdf-output-detail", "无法完成操作"))
            .firstMatch
        chooseMenuAction(in: app, item: menuItem(in: app, identifier: identifier, label: label),
                         label: label, acknowledgement: started, file: file, line: line)
    }

    @MainActor
    func menuItem(in app: XCUIApplication, identifier: String, label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", identifier, label)).firstMatch
    }

    @MainActor
    func chooseMenuAction(in app: XCUIApplication, item: XCUIElement, label: String,
                          acknowledgement: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let name = "iToolbox-Menu-" + label
        func rowIsVisible() -> Bool {
            guard item.exists, item.isEnabled else { return false }
            let frame = item.frame
            return !frame.isEmpty && app.frame.contains(frame)
        }

        guard !acknowledgement.exists else {
            return failInteraction(in: app, name: name, reason: "点按「\(label)」前已有操作结果或进度",
                                   file: file, line: line)
        }
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true"),
            object: item)
        if XCTWaiter.wait(for: [ready], timeout: 8) == .completed {
            item.tap()
            if acknowledgement.waitForExistence(timeout: 4) { return }
        }
        if acknowledgement.exists { return }
        // The native popup may expose a stale hit point. Use the row's current
        // center once, while the same enabled row is still on screen.
        if rowIsVisible(), !acknowledgement.exists {
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        guard acknowledgement.waitForExistence(timeout: 6) else {
            let reason = rowIsVisible()
                ? "「\(label)」仍在菜单中，未出现操作进度或结果"
                : "「\(label)」的菜单项已不可见，未出现操作进度或结果"
            return failInteraction(in: app, name: name, reason: reason, file: file, line: line)
        }
    }

    @MainActor
    func failInteraction(in app: XCUIApplication, name: String, reason: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = name + "-Accessibility"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTFail(reason, file: file, line: line)
    }
}

final class PDFTests: XCTestCase {
    @MainActor
    func testRotateAndExportSecondPage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", "2", "-itb-pdf-fixture"]
        app.launch()

        func find(_ id: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: id == "pdf-output-detail" ? 35 : 10), "缺少 \(id)")
            return item
        }
        func tap(_ item: XCUIElement) {
            if !item.isHittable {
                if item.frame.midY < app.frame.midY { app.swipeDown() }
                else { app.swipeUp() }
            }
            XCTAssertTrue(item.isHittable && item.isEnabled, "无法操作 \(item.identifier)")
            item.tap()
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 12))
        filesTab.tap()
        tap(find("tool-PDF 工具"))
        let second = find("pdf-page-2")
        tap(second)
        tap(find("pdf-rotate"))
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "90"),
                                                object: second)
        wait(for: [rotated], timeout: 6)
        let export = find("pdf-export")
        XCTAssertEqual(export.label, "导出所选")
        capture("iToolbox-PDF")
        tap(export)
        XCTAssertTrue(find("pdf-share").isEnabled)
        capture("iToolbox-PDF-Export")
        tap(find("pdf-output-close"))
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                              object: app.descendants(matching: .any)["pdf-output-detail"].firstMatch)
        wait(for: [closed], timeout: 10)
        tap(find("pdf-export-options"))
        choosePDFExport(in: app, identifier: "pdf-export-images", label: "PDF 转图片")
        let detail = find("pdf-output-detail")
        XCTAssertTrue(detail.label.hasSuffix(".png"), "选中一页应只导出一张图片")
        XCTAssertTrue(find("pdf-share").isEnabled)
        tap(find("images-save"))
        let saved = app.descendants(matching: .any)["images-saved"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 30), "导出 PNG 后相册应确认保存")
        XCTAssertTrue(saved.label.contains("已保存 1 张图片到相册"))
        XCTAssertFalse(app.descendants(matching: .any)["images-save"].firstMatch.exists)
        capture("iToolbox-PDF-PNG")
        tap(find("pdf-output-close"))
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue((second.value as? String)?.contains("90") == true, "导出不得重置旋转与选页")
        XCTAssertEqual(find("pdf-export").label, "导出所选")
    }
}
#endif
