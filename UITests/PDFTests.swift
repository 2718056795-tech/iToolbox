#if targetEnvironment(simulator)
import XCTest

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
            XCTAssertTrue(item.waitForExistence(timeout: 10), "缺少 \(id)")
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
        tap(find("pdf-export-options"))
        let png = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "pdf-export-images", "PDF 转图片")).firstMatch
        XCTAssertTrue(png.waitForExistence(timeout: 8))
        tap(png)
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
    }
}
#endif
