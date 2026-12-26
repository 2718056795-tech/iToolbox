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
            tap("tool-文档工坊")
            XCTAssertTrue(app.navigationBars["文档工坊"].waitForExistence(timeout: 10))
            capture("Home")
            tap("document-compose")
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
            tap("document-flows")
            XCTAssertTrue(app.navigationBars["工作流"].waitForExistence(timeout: 10))
            capture("Flows")
        }
    }
#endif
