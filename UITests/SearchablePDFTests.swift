#if targetEnvironment(simulator)
import XCTest

final class SearchablePDFTests: XCTestCase {
    @MainActor
    func testExportAndShareImageOnlyPDF() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-itb-picker-fixture", "-itb-folder-fixture", "-itb-scan-fixture"]
        app.launch()

        let elements = app.descendants(matching: .any)
        func tap(_ element: XCUIElement, named name: String) {
            XCTAssertTrue(element.waitForExistence(timeout: 15), "找不到\(name)")
            if !element.isHittable {
                if element.frame.midY < app.frame.midY { app.swipeDown() }
                else { app.swipeUp() }
            }
            XCTAssertTrue(element.isHittable && element.isEnabled, "无法点按\(name)")
            element.tap()
        }
        func capture(_ suffix: String = "") {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "iToolbox-SearchablePDF" + suffix
            shot.lifetime = .keepAlways
            add(shot)
        }

        tap(app.tabBars.buttons["文件"].firstMatch, named: "文件标签页")
        tap(elements["tool-PDF 工具"].firstMatch, named: "PDF 工具")
        tap(elements["import-folder"].firstMatch, named: "按文件夹筛选")
        let name = "ITBPickerScan.pdf"
        let scan = elements.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        tap(scan, named: name)
        tap(app.buttons["导入已选的 1 项"].firstMatch, named: "导入所选扫描件")

        let imported = elements.matching(NSPredicate(
            format: "identifier == %@ OR identifier == %@", "pdf-page-1", "import-error")).firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout: 20), "扫描件未完成导入")
        XCTAssertEqual(imported.identifier, "pdf-page-1", "扫描件导入失败，\(imported.label)")
        XCTAssertTrue(imported.label.contains(name), "应导入所选的纯图片 PDF")
        XCTAssertFalse(elements["pdf-page-2"].firstMatch.exists)

        tap(elements["pdf-export-options"].firstMatch, named: "下方更多导出方式")
        let searchable = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "pdf-export-searchable", "可搜索 PDF")).firstMatch
        tap(searchable, named: "可搜索 PDF")

        // A simulator OCR failure is a failed export. Keep the app's actual
        // diagnostic alongside the screenshot instead of skipping the test.
        let outcome = elements.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "pdf-output-detail", "无法完成操作")).firstMatch
        let finished = outcome.waitForExistence(timeout: 90)
        let alert = app.alerts.firstMatch
        if alert.exists {
            capture("-Error")
            let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
            return XCTFail("纯图片 PDF 的本机识别或文字层验证失败，\(message)")
        }
        guard finished, outcome.identifier == "pdf-output-detail" else {
            capture("-Timeout")
            return XCTFail("未收到可搜索 PDF 导出结果，检查模拟器本机文字识别与导出进度")
        }
        XCTAssertEqual(outcome.label, "可搜索.pdf")
        XCTAssertTrue(app.staticTexts["已生成 1 个文件"].firstMatch.waitForExistence(timeout: 5))
        let share = elements["pdf-share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 8) && share.isEnabled)
        capture()

        // The filename is already on the result sheet. Require a system share
        // action or activity list to appear, without choosing a destination.
        let activity = elements.matching(NSPredicate(format:
            "identifier == 'ActivityListView' OR label CONTAINS %@ OR label CONTAINS %@ OR label == %@ OR label == %@",
            "存储到", "Save to Files", "拷贝", "Copy")).firstMatch
        XCTAssertFalse(activity.exists)
        tap(share, named: "存到文件或分享")
        XCTAssertTrue(activity.waitForExistence(timeout: 25), "点击分享后没有出现系统分享面板")
        capture("-Share")
    }
}
#endif
