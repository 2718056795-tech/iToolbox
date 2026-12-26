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
    }
#endif
