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
            XCTAssertFalse(elements["tool-PDF 转图片"].firstMatch.exists)
            XCTAssertFalse(elements["tool-多图转 PDF"].firstMatch.exists)
            XCTAssertFalse(app.staticTexts["文档转换"].firstMatch.exists)
            capture("Home")
            tap("tool-PDF 工具")
            XCTAssertTrue(elements["pdf-action-compress"].firstMatch.waitForExistence(timeout: 8))
            for id in ["pdf-toPDF", "pdf-fromPDF", "pdf-action-word", "pdf-action-extractText",
                       "pdf-action-searchable", "pdf-table-source", "pdf-action-split", "pdf-action-crop",
                       "pdf-action-watermark", "pdf-action-sign", "pdf-action-ink"] {
                XCTAssertEqual(elements.matching(identifier: id).count, 1, id)
            }
            capture("PDF")
            tap("pdf-toPDF")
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
            app.navigationBars["PDF 工具"].buttons.firstMatch.tap()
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
            let mode = all["word-mode"].firstMatch
            XCTAssertTrue(mode.waitForExistence(timeout: 15))
            XCTAssertTrue(mode.label.contains("图文混排") || (mode.value as? String)?.contains("图文混排") == true
                          || app.staticTexts["图文混排"].firstMatch.exists)
            let options = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            options.name = "iToolbox-Workshop-WordOptions"
            options.lifetime = .keepAlways
            add(options)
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
