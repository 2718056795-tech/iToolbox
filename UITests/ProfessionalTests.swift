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
    func testHostedCADOpensSystemFilePickerDirectly() {
        let app = enter("3D 文件", fixture: "-itb-hosted-filter")
        let items = app.descendants(matching: .any)
        let open = app.buttons["cad-open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertFalse(items["import-folder"].firstMatch.exists)
        XCTAssertFalse(items["import-direct"].firstMatch.exists)
        XCTAssertFalse(items["import-paste"].firstMatch.exists)
        open.tap()

        let cancel = app.navigationBars.buttons.matching(NSPredicate(
            format: "label IN %@", ["取消", "Cancel", "关闭", "Close"] as NSArray)).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        XCTAssertFalse(items["import-select-directory"].firstMatch.exists)
        XCTAssertFalse(items["import-select-direct"].firstMatch.exists)
        cancel.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"),
                                             object: open)], timeout: 10)
    }

    @MainActor
    func testReadZemaxStartingAtFirstGlassAndSelectSurface() {
        let app = enter("光学文件", fixture: "-itb-optics-fixture")
        let items = app.descendants(matching: .any)
        let summary = items["optics-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        XCTAssertTrue(summary.label.contains("5 个面"))
        let section = items["optics-section"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 10))
        XCTAssertTrue(section.label.contains("2D 截面") && section.label.contains("1 片"), section.label)
        let lensData = app.staticTexts["Lens Data"].firstMatch
        XCTAssertTrue(lensData.exists)
        XCTAssertLessThan(section.frame.midY, lensData.frame.midY)
        let item = app.buttons["optics-surface-2"].firstMatch
        if !item.isHittable { app.swipeUp() }
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        XCTAssertTrue(item.label.contains("S2"), item.label)
        let value = item.value as? String ?? ""
        XCTAssertTrue(value.contains("N-BK7"), value)
        let range = items["optics-section-range"].firstMatch
        XCTAssertTrue(range.waitForExistence(timeout: 10))
        XCTAssertEqual(range.value as? String, "镜组")
        capture("Optics")
        range.tap()
        let full = app.buttons.matching(NSPredicate(
            format: "identifier == 'optics-section-range-full' OR label == '全范围'")).firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 8))
        full.tap()
        capture("OpticsFullRange")
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "全范围"),
                                             object: range)], timeout: 8)
        range.tap()
        let lensGroup = app.buttons.matching(NSPredicate(
            format: "identifier == 'optics-section-range-focus' OR label == '镜组'")).firstMatch
        XCTAssertTrue(lensGroup.waitForExistence(timeout: 8))
        lensGroup.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "镜组"),
                                             object: range)], timeout: 8)
        item.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已选 S2"),
                                             object: section)], timeout: 10)
        XCTAssertFalse(app.segmentedControls.buttons["原文"].firstMatch.exists)
        XCTAssertFalse(items["optics-source"].firstMatch.exists)
        XCTAssertFalse(items["optics-export"].firstMatch.exists)
    }
}
#endif
