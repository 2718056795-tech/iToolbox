#if targetEnvironment(simulator)
import XCTest

final class CADAndOpticsTests: XCTestCase {
    @MainActor
    private func enter(_ tool: String, fixture: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", fixture]
        app.launch()
        let tab = app.tabBars.buttons["工具"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let entry = app.descendants(matching: .any)["tool-" + tool].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 12))
        if !entry.isHittable { app.swipeUp() }
        entry.tap()
        return app
    }

    @MainActor
    private func capture(_ name: String) {
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "iToolbox-" + name
        screen.lifetime = .keepAlways
        add(screen)
    }

    @MainActor
    func testReadStepAndIsolateLens() {
        let app = enter("3D 文件", fixture: "-itb-cad-fixture")
        let items = app.descendants(matching: .any)
        let loaded = items.matching(NSPredicate(format: "identifier == 'cad-parts' OR identifier == 'import-error'")).firstMatch
        XCTAssertTrue(loaded.waitForExistence(timeout: 140))
        capture("CAD")
        XCTAssertEqual(loaded.identifier, "cad-parts", loaded.label)
        let size = items["cad-size"].firstMatch
        XCTAssertTrue(size.label.contains("76") && size.label.contains("46") && size.label.contains("60"), size.label)
        loaded.tap()
        let lens = items["cad-part-2"].firstMatch
        XCTAssertTrue(lens.waitForExistence(timeout: 10))
        XCTAssertTrue(lens.label.contains("Lens ring"), lens.label)
        lens.tap()
        let all = items["cad-all"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 15))
        XCTAssertTrue(size.label.contains("36"), size.label)
        capture("CAD-Lens")
        all.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: all)], timeout: 10)
    }

    @MainActor
    func testReadZemaxAndShowSource() {
        let app = enter("光学文件", fixture: "-itb-optics-fixture")
        let items = app.descendants(matching: .any)
        let summary = items["optics-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        XCTAssertTrue(summary.label.contains("4 个面"))
        let item = items["optics-surface-1"].firstMatch
        if !item.isHittable { app.swipeUp() }
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        let value = item.value as? String ?? ""
        XCTAssertTrue(value.contains("52") && value.contains("N-BK7"), value)
        capture("Optics")
        let source = app.segmentedControls.buttons["原文"].firstMatch
        if !source.isHittable { app.swipeDown() }
        source.tap()
        XCTAssertTrue(items["optics-source"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(items["optics-export"].firstMatch.isEnabled)
    }
}
#endif
