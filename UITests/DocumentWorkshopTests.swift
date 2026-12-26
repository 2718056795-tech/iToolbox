#if targetEnvironment(simulator)
    import XCTest

    final class DocumentWorkshopTests: XCTestCase {
        @MainActor func testReorderPreviewSaveAndWorkflow() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-itb-document-fixture"]
            app.launch()
            func capture(_ name: String) {
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "iToolbox-Workshop-" + name
                shot.lifetime = .keepAlways
                add(shot)
            }
            func tap(_ id: String) {
                let control = app.descendants(matching: .any)[id].firstMatch
                for _ in 0..<3 {
                    if control.waitForExistence(timeout: 2) && control.isHittable { break }
                    app.swipeUp()
                }
                XCTAssertTrue(control.waitForExistence(timeout: 10), id)
                control.tap()
            }
            XCTAssertTrue(app.tabBars.buttons["文件"].firstMatch.waitForExistence(timeout: 20))
            app.tabBars.buttons["文件"].firstMatch.tap()
            let elements = app.descendants(matching: .any)
            XCTAssertTrue(elements["tool-PDF 工具"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(elements["tool-文档工坊"].firstMatch.exists)
            XCTAssertFalse(app.staticTexts["本机处理"].firstMatch.exists)
            capture("Home")
            tap("tool-PDF 工具")
            XCTAssertTrue(elements["pdf-action-compress"].firstMatch.waitForExistence(timeout: 8))
            XCTAssertFalse(elements["pdf-多图转 PDF"].firstMatch.exists)
            XCTAssertFalse(elements["pdf-PDF 转图片"].firstMatch.exists)
            capture("PDF")
            app.navigationBars["PDF 工具"].buttons.element(boundBy: 0).tap()
            tap("tool-多图转 PDF")
            tap("media-arrange")
            tap("up")
            capture("Order")
            tap("process")
            XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 20))
            let size = app.staticTexts["result-size"].firstMatch
            XCTAssertTrue(size.waitForExistence(timeout: 10))
            XCTAssertFalse(size.label.contains("−0%"))
            capture("Preview")
            tap("save")
            XCTAssertTrue(app.buttons["share"].waitForExistence(timeout: 20))
            capture("Saved")
            tap("done")
            XCTAssertTrue(app.navigationBars["多图转 PDF"].waitForExistence(timeout: 8))
            app.navigationBars["多图转 PDF"].buttons.element(boundBy: 0).tap()
            tap("tool-工作流")
            XCTAssertTrue(app.navigationBars["工作流"].waitForExistence(timeout: 10))
            capture("Flows")
        }

        @MainActor func testConvertPickedPDFToWordAndSave() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                   "-itb-picker-fixture", "-itb-folder-fixture"]
            app.launch()
            func touch(_ element: XCUIElement) {
                XCTAssertTrue(element.waitForExistence(timeout: 20))
                if !element.isHittable { app.swipeUp() }
                XCTAssertTrue(element.isEnabled && element.isHittable)
                element.tap()
            }
            let all = app.descendants(matching: .any)
            touch(app.tabBars.buttons["文件"].firstMatch)
            touch(all["tool-PDF 工具"].firstMatch)
            touch(all["pdf-action-word"].firstMatch)
            touch(all["document-folder"].firstMatch)
            touch(all.matching(NSPredicate(format:"label CONTAINS %@", "ITBPickerPages.pdf")).firstMatch)
            touch(app.buttons["导入已选的 1 项"].firstMatch)
            touch(all["process"].firstMatch)
            let file = all.matching(NSPredicate(format:"label CONTAINS %@", "ITBPickerPages.docx")).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout:20))
            touch(app.buttons["save"].firstMatch)
            XCTAssertTrue(app.buttons["share"].firstMatch.waitForExistence(timeout:20))
            XCTAssertTrue(file.exists)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "iToolbox-Workshop-Word"
            shot.lifetime = .keepAlways
            add(shot)
        }
    }
#endif
