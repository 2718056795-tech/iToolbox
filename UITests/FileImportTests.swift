#if targetEnvironment(simulator)
import XCTest

final class FileImportTests: XCTestCase {
    @MainActor
    func testPDFThroughFiles() {
        checkImport("ITBPickerPages")
    }

    @MainActor
    func testNotesFromTextThroughFiles() {
        checkImport("ITBPickerText", expectedText: ["ITBTEXTPROOF", "中文文档导入成功。"])
    }

    @MainActor
    func testNotesFromWordThroughFiles() {
        checkImport("ITBPickerWord", expectedText: ["ITBWORDPROOF"])
    }

    @MainActor
    func testNotesFromPDFThroughFiles() {
        checkImport("ITBPickerPages", expectedText: ["ITBPDFFIRST", "ITBPDFSECOND"])
    }

    @MainActor
    private func checkImport(_ filename: String, expectedText: [String]? = nil) {
        continueAfterFailure = false
        let notes = expectedText != nil
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-picker-fixture"]
        app.launch()

        func capture(_ stage: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "iToolbox-Files-\(notes ? "Notes" : "PDF")-\(filename)-\(stage)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func fail(_ message: String) {
            capture("Failure")
            print(app.debugDescription)
            XCTFail(message)
        }
        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any)[id].firstMatch
        }
        func tap(_ control: XCUIElement) {
            XCTAssertTrue(control.waitForExistence(timeout: 15))
            if !control.isHittable { app.swipeUp() }
            XCTAssertTrue(control.isHittable && control.isEnabled)
            control.tap()
        }

        tap(app.tabBars.buttons["工具"].firstMatch)
        tap(element(notes ? "tool-Markdown 笔记" : "tool-PDF 工具"))
        let result = element(notes ? "notes-editor" : "pdf-page-2")
        XCTAssertFalse(result.exists, "导入前工作区必须为空")
        tap(element(notes ? "notes-import" : "pdf-import"))

        // Files can omit the extension or append a localized date and size.
        // Its language may differ from the host app's launch language.
        let file = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", filename)).firstMatch
        func visible(_ timeout: TimeInterval) -> Bool {
            file.waitForExistence(timeout: timeout) && file.isHittable && file.isEnabled
        }
        @discardableResult
        func choose(_ labels: [String], in query: XCUIElementQuery, timeout: TimeInterval = 2) -> Bool {
            let matches = query.matching(NSPredicate(format: "label IN %@", labels as NSArray))
            guard matches.firstMatch.waitForExistence(timeout: timeout),
                  let item = matches.allElementsBoundByIndex.first(where: { $0.isEnabled && $0.isHittable })
            else { return false }
            item.tap()
            return true
        }

        if !visible(5) {
            // A fresh simulator may show the Files introduction before the first document.
            for _ in 0..<2 {
                guard choose(["继续", "Continue", "开始使用", "Get Started", "好", "OK"], in: app.buttons)
                else { break }
                if visible(3) { break }
            }
        }
        if !visible(1) {
            // directoryURL is a hint. Browse explicitly if Files opened Recents instead.
            let browse = ["浏览", "Browse"]
            let items = app.descendants(matching: .any)
            choose(browse, in: app.tabBars.buttons)
            if !visible(1) {
                let local = ["我的 iPhone", "On My iPhone"]
                if !choose(local, in: items) {
                    choose(browse, in: app.buttons)
                    choose(local, in: items)
                }
                choose(["iToolbox"], in: items, timeout: 5)
            }
        }
        guard visible(8) else { return fail("系统文件选择器未显示可选文件 \(filename)") }
        capture("Picker")
        file.tap()
        // PDF imports allow multiple selection and normally require Open.
        // Single-selection pickers can dismiss automatically.
        if !result.waitForExistence(timeout: 1) {
            let confirm = app.buttons.matching(NSPredicate(
                format: "label MATCHES[c] %@", #"^(打开|Open|添加|Add|完成|Done|确认|Confirm|选取|Choose)(\s*[（(]?[0-9]+.*)?$"#))
                .firstMatch
            if confirm.waitForExistence(timeout: 4), confirm.isEnabled, confirm.isHittable { confirm.tap() }
        }
        guard result.waitForExistence(timeout: 18) else { return fail("选取 \(filename) 后未出现导入结果") }
        capture("Imported")
        if let expectedText {
            let text = result.value as? String ?? ""
            for marker in expectedText { XCTAssertTrue(text.contains(marker), "笔记缺少正文 \(marker)") }
        } else {
            XCTAssertTrue(element("pdf-page-1").exists)
            XCTAssertFalse(element("pdf-page-3").exists)
        }
    }
}
#endif
