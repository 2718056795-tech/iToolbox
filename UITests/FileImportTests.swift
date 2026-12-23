#if targetEnvironment(simulator)
import XCTest

final class FileImportTests: XCTestCase {
    @MainActor
    func testPDFThroughFiles() {
        checkImport("01-Pages")
    }

    @MainActor
    func testPDFThroughSystemFolderGrant() {
        checkImport("01-Pages", selectDirectory: true)
    }

    @MainActor
    func testNotesFromTextThroughFiles() {
        checkImport("04-Windows", expectedText: ["中文文档导入成功。"])
    }

    @MainActor
    func testNotesFromTextThroughSystemFolderGrant() {
        checkImport("04-Windows", expectedText: ["中文文档导入成功。"], selectDirectory: true)
    }

    @MainActor
    func testNotesFromWordThroughFiles() {
        checkImport("03-Word", expectedText: ["海岸观察记录"])
    }

    @MainActor
    func testNotesFromPDFThroughFiles() {
        checkImport("01-Pages", expectedText: ["NORTH COAST", "LIGHTHOUSE"])
    }

    @MainActor
    private func checkImport(_ filename: String, expectedText: [String]? = nil, selectDirectory: Bool = false) {
        continueAfterFailure = false
        let notes = expectedText != nil
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-picker-fixture"]
        app.launch()

        func capture(_ stage: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            let screen = selectDirectory ? "Folder" : notes ? "Notes" : "PDF"
            attachment.name = "iToolbox-Files-\(screen)-\(filename)-\(stage)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func fail(_ message: String) {
            capture("Failure")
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

        tap(app.tabBars.buttons["文件"].firstMatch)
        tap(element(notes ? "tool-Markdown 笔记" : "tool-PDF 工具"))
        let result = element(notes ? "notes-editor" : "pdf-page-2")
        XCTAssertFalse(result.exists, "导入前工作区必须为空")
        let importer = element(selectDirectory ? "import-folder" : notes ? "notes-import" : "pdf-import")
        let error = element("import-error")
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", filename)).firstMatch
        // Match only the system picker's navigation control, never an app action.
        let open = app.navigationBars.buttons.matching(NSPredicate(
            format: "label MATCHES[c] %@", #"^(打开|Open|选取|Choose|选择|Select|添加|Add|完成|Done)(\s*[（(]?[0-9]+.*)?$"#))
            .firstMatch

        func ready(_ item: XCUIElement, timeout: TimeInterval) -> Bool {
            let predicate = NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true")
            let expectation = XCTNSPredicateExpectation(predicate: predicate, object: item)
            return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
        }

        @discardableResult
        func choose(_ labels: [String], in query: XCUIElementQuery) -> Bool {
            let item = query.matching(NSPredicate(format: "label IN %@", labels as NSArray)).firstMatch
            guard ready(item, timeout: 2) else { return false }
            item.tap()
            return true
        }

        func showFile() -> Bool {
            let deadline = Date(timeIntervalSinceNow: 60)
            let folderPredicate = NSPredicate(format: "label BEGINSWITH[c] %@", "ITBFiles")
            let currentFolder = app.navigationBars.descendants(matching: .any).matching(folderPredicate).firstMatch
            if selectDirectory && currentFolder.waitForExistence(timeout: 4) { return true }
            if ready(file, timeout: 5) { return true }
            // Allow for the first-run Files introduction. The picker may use
            // the simulator language instead of the host app's language.
            for _ in 0..<2 {
                guard choose(["继续", "Continue", "开始使用", "Get Started"], in: app.buttons) else { break }
                if ready(file, timeout: 3) { return true }
            }
            let folder = app.cells.matching(folderPredicate).firstMatch
            if !file.exists && !currentFolder.exists {
                // The samples belong to another app. Do not provide a path,
                // pre-authorize the directory or bypass the remote picker.
                let browse = ["浏览", "Browse"]
                let local = ["我的iPhone", "我的 iPhone", "On My iPhone"]
                if !ready(folder, timeout: 1) { choose(browse, in: app.tabBars.buttons) }
                if !file.exists && !currentFolder.exists && !ready(folder, timeout: 3) {
                    let items = app.descendants(matching: .any)
                    if !choose(local, in: items) {
                        choose(browse, in: app.navigationBars.buttons)
                        choose(local, in: items)
                    }
                }
                if !file.exists && ready(folder, timeout: 8) { folder.tap() }
            }
            if selectDirectory && currentFolder.waitForExistence(timeout: 8) { return true }
            return ready(file, timeout: max(1, deadline.timeIntervalSinceNow))
        }

        tap(importer)
        var retried = false
        if !showFile() {
            // A stalled remote extension can present an empty sheet with no
            // controls. Dismiss and reopen the same picker at most once.
            guard !error.exists, !(importer.exists && importer.isHittable) else { return fail("系统选取器未载入文件") }
            capture("ColdStart")
            if !choose(["取消", "Cancel"], in: app.navigationBars.buttons) {
                let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09))
                let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
                top.press(forDuration: 0.1, thenDragTo: bottom)
            }
            guard ready(importer, timeout: 10), !error.exists else { return fail("系统选取器无法重新打开") }
            retried = true
            importer.tap()
            guard showFile() else { return fail("重试后系统选取器仍未显示 \(filename)") }
        }
        capture("Picker")
        if selectDirectory {
            guard ready(open, timeout: 10) else { return fail("系统未提供选取当前目录的操作") }
            open.tap()
            // Scope any system permission prompt to this synthetic directory.
            let alert = app.alerts.firstMatch
            if alert.waitForExistence(timeout: 3),
               alert.staticTexts.allElementsBoundByIndex.contains(where: { $0.label.contains("ITBFiles") }) {
                choose(["允许", "Allow", "打开", "Open"], in: alert.buttons)
            }
            func row(_ name: String) -> XCUIElement {
                app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            }
            let document = row(filename + (notes ? ".txt" : ".pdf"))
            guard ready(document, timeout: 25) else { return fail("系统文件夹选择后未进入应用内筛选列表") }
            XCTAssertEqual(row("03-Word.docx").exists, notes)
            XCTAssertEqual(row("04-Windows.txt").exists, notes)
            capture("Filtered")
            document.tap()
            if !notes { tap(app.buttons["导入已选的 1 项"].firstMatch) }
            guard ready(result, timeout: 20) else { return fail("从外部目录选择后未读到文件") }
            if let expectedText {
                let text = result.value as? String ?? ""
                for marker in expectedText { XCTAssertTrue(text.contains(marker)) }
            } else {
                XCTAssertTrue(element("pdf-page-1").exists)
            }
            XCTAssertFalse(error.exists)
            capture("Imported")
            return
        }
        file.tap()
        // Some hosts force multi-select for all formats. Prefer the picker
        // confirmation over tapping an already selected cell a second time.
        if ready(open, timeout: notes ? 3 : 20) {
            capture("Selected")
            open.tap()
        } else if !notes && !result.exists {
            return fail("选中 PDF 后系统「打开」按钮不可操作")
        }

        // A visible document in the system sheet is never an import result.
        // Retry the actual user action only if that sheet is still active.
        if !ready(result, timeout: 25) {
            guard !error.exists else { return fail("应用报告 \(filename) 导入失败") }
            guard !retried, file.exists, file.isHittable else {
                return fail(importer.exists && importer.isHittable ? "已返回应用但没有导入结果" : "系统文件选取超时")
            }
            capture("Retry")
            if ready(open, timeout: 5) {
                open.tap()
            } else if notes && !file.isSelected {
                file.tap()
            } else {
                return fail("系统未保留选中状态或「打开」按钮不可用")
            }
            guard ready(result, timeout: 25) else { return fail("重新选取 \(filename) 后仍未出现导入结果") }
        }
        XCTAssertFalse(error.exists, "单文件导入不应报告错误")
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
