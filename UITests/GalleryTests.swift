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
            if !item.waitForExistence(timeout: 8) {
                failInteraction(in: app, name: "iToolbox-Gallery-Missing-" + identifier,
                                reason: "图集流程缺少 \(identifier)")
            }
            return item
        }

        let filesTab = app.tabBars.buttons["文件"].firstMatch
        guard filesTab.waitForExistence(timeout: 12), filesTab.isEnabled, filesTab.isHittable else {
            return failInteraction(in: app, name: "iToolbox-Gallery-FilesTab", reason: "文件标签不可点按")
        }
        filesTab.tap()
        let download = find("tool-链接下载")
        guard download.isEnabled, download.isHittable, !download.frame.isEmpty,
              app.frame.contains(download.frame) else {
            return failInteraction(in: app, name: "iToolbox-Gallery-DownloadEntry", reason: "链接下载入口不可点按")
        }
        download.tap()
        let input = find("link-input")
        let resolve = find("link-resolve")
        guard resolve.isEnabled, resolve.isHittable else {
            return failInteraction(in: app, name: "iToolbox-Gallery-Resolve",
                                   reason: "预填链接未生效或解析按钮不可点按")
        }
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
        find("link-preview").tap()
        find("link-preview-next").tap()
        let atSecond = app.navigationBars["图片 2 / 3"].firstMatch
        XCTAssertTrue(atSecond.waitForExistence(timeout: 10))
        XCTAssertTrue(find("link-preview-image-2").exists)
        let toggle = find("link-preview-select")
        XCTAssertEqual(toggle.value as? String, "未选")
        toggle.tap()
        let selected = NSPredicate(format: "value == %@", "已选")
        wait(for: [XCTNSPredicateExpectation(predicate: selected, object: toggle)], timeout: 10)
        let preview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        preview.name = "iToolbox-GalleryPreview"
        preview.lifetime = .keepAlways
        add(preview)
        find("link-preview-done").tap()
        wait(for: [XCTNSPredicateExpectation(predicate: selected, object: second)], timeout: 12)
        XCTAssertTrue(input.exists && save.isEnabled)
        XCTAssertEqual(first.value as? String, "未选")
        XCTAssertEqual(third.value as? String, "未选")
        // Never launch Photos or request authorization in the simulator.
    }

    @MainActor
    func testQuotedAttachmentSelectionAndPreviewSource() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-quote-fixture"]
        app.launch()

        func find(_ identifier: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 12), "缺少 \(identifier)")
            return item
        }

        let files = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 15))
        let ready = NSPredicate(format: "isHittable == true")
        wait(for: [XCTNSPredicateExpectation(predicate: ready, object: files)], timeout: 12)
        files.tap()
        find("tool-链接下载").tap()
        find("link-resolve").tap()

        let original = find("link-item-1")
        let quote = find("link-item-2")
        let originalSource = "本帖附件"
        let quoteSource = "引用帖附件 · @coast_quote"
        XCTAssertTrue(app.staticTexts[originalSource].firstMatch.exists)
        XCTAssertTrue(app.staticTexts[quoteSource].firstMatch.exists)
        XCTAssertTrue(original.label.contains(originalSource))
        XCTAssertTrue(quote.label.contains(quoteSource))
        XCTAssertEqual(original.value as? String, "未选")
        XCTAssertEqual(quote.value as? String, "未选")
        let share = find("link-share")
        XCTAssertFalse(share.isEnabled)

        // A one-to-one quote pair should leave room for the save action
        // without scrolling the composer off the screen on this test phone.
        XCTAssertEqual(original.frame.minY, quote.frame.minY, accuracy: 1)
        XCTAssertLessThanOrEqual(original.frame.maxX, quote.frame.minX)
        XCTAssertEqual(original.frame.width, quote.frame.width, accuracy: 1)
        XCTAssertTrue(quote.isHittable)
        quote.tap()
        let selected = NSPredicate(format: "value == %@", "已选")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: quote)], timeout: 8) != .completed {
            quote.tap()
        }
        wait(for: [XCTNSPredicateExpectation(predicate: selected, object: quote)], timeout: 8)
        XCTAssertEqual(original.value as? String, "未选")
        XCTAssertTrue(share.isEnabled)
        let save = find("link-photos")
        XCTAssertTrue(save.isEnabled && save.isHittable)
        XCTAssertTrue(share.isHittable)
        XCTAssertTrue(find("link-resolve").isHittable)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "iToolbox-DownloadQuote"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let preview = find("link-preview")
        if !preview.isHittable { app.swipeDown() }
        XCTAssertTrue(preview.isHittable)
        preview.tap()
        let source = find("link-preview-origin")
        XCTAssertEqual(source.label, quoteSource)
        XCTAssertTrue(find("link-preview-image-2").label.contains(quoteSource))
        XCTAssertEqual(find("link-preview-select").value as? String, "已选")
        let shown = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shown.name = "iToolbox-DownloadQuotePreview"
        shown.lifetime = .keepAlways
        add(shown)
        find("link-preview-prev").tap()
        XCTAssertTrue(find("link-preview-image-1").label.contains(originalSource))
        XCTAssertEqual(source.label, originalSource)
        XCTAssertEqual(find("link-preview-select").value as? String, "未选")

        find("link-preview-done").tap()
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        XCTAssertEqual(original.value as? String, "未选")
        XCTAssertEqual(quote.value as? String, "已选")
        XCTAssertTrue(share.isEnabled)
        // PhotoKit is preauthorized for additions on the disposable simulator.
        // Verify the selected quote alone advances, and cannot be saved twice.
        wait(for: [XCTNSPredicateExpectation(predicate: ready, object: save)], timeout: 10)
        save.tap()
        let count = app.descendants(matching: .any)["link-saved-count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 45))
        XCTAssertTrue(count.label.contains("已保存 1 项到相册"), count.label)
        XCTAssertEqual(quote.value as? String, "已保存，已选")
        XCTAssertEqual(original.value as? String, "未选")
        XCTAssertFalse(save.isEnabled)
        let saved = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        saved.name = "iToolbox-DownloadQuoteSaved"
        saved.lifetime = .keepAlways
        add(saved)
    }
}
#endif
