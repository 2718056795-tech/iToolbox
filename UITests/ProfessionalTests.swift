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
        let change = app.navigationBars.buttons["更换文件"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        change.tap()
        let cancel = app.navigationBars.buttons.matching(NSPredicate(
            format: "label IN %@", ["取消", "Cancel", "关闭", "Close"] as NSArray)).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 20))
        XCTAssertFalse(items["import-select-directory"].firstMatch.exists)
        cancel.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"),
                                             object: all)], timeout: 12)
        XCTAssertTrue(size.label.contains("36"), "取消更换文件后应保留当前零件与尺寸")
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
        XCTAssertFalse(value.contains("DIAM"))
        let aperture = app.segmentedControls.buttons["口径"].firstMatch
        XCTAssertTrue(aperture.waitForExistence(timeout: 10))
        aperture.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'DIAM'"),
                                             object: item)], timeout: 12)
        let radii = item.value as? String ?? ""
        XCTAssertTrue(radii.contains("DIAM） 10") && radii.contains("CLAP / FLAP） 11")
                      && radii.contains("MEMA） 12"), radii)
        capture("OpticsAperture")
        app.segmentedControls.buttons["面型"].firstMatch.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'STANDARD'"),
                                             object: item)], timeout: 12)
        app.segmentedControls.buttons["处方"].firstMatch.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'N-BK7'"),
                                             object: item)], timeout: 12)
        let range = items["optics-section-range"].firstMatch
        XCTAssertTrue(range.waitForExistence(timeout: 10))
        XCTAssertEqual(range.value as? String, "镜组")
        capture("Optics")
        range.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "全范围"),
                                             object: range)], timeout: 15)
        capture("OpticsFullRange")
        range.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "镜组"),
                                             object: range)], timeout: 15)
        item.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已选 S2"),
                                             object: section)], timeout: 10)
        let details = app.buttons["optics-details"].firstMatch
        XCTAssertTrue(details.label.contains("S2"), details.label)
        details.tap()
        let done = app.buttons["optics-details-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 12))
        capture("OpticsDetail")
        done.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"),
                                             object: aperture)], timeout: 10)
        XCTAssertEqual(section.value as? String, "已选 S2")
        XCTAssertFalse(app.segmentedControls.buttons["原文"].firstMatch.exists)
        XCTAssertFalse(items["optics-source"].firstMatch.exists)
        XCTAssertFalse(items["optics-export"].firstMatch.exists)
    }

    @MainActor
    func testTraceThreeFieldsInspectSurfaceAndResetZoom() {
        let app = enter("光学文件", fixture: "-itb-optics-rays-fixture")
        let items = app.descendants(matching: .any)
        let plot = items["optics-section"].firstMatch
        XCTAssertTrue(plot.waitForExistence(timeout: 20))
        XCTAssertTrue(plot.label.contains("3 片"), plot.label)
        let rays = app.buttons["optics-rays"].firstMatch
        XCTAssertTrue(rays.waitForExistence(timeout: 10))
        XCTAssertEqual(rays.value as? String, "3 个视场，9 条光线")
        capture("OpticsRays")

        func expectValue(_ element: XCUIElement, _ value: String) {
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                                  object: element)], timeout: 12)
        }
        // First surface after the separate diaphragm, near the middle of the chart.
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0.465, dy: 0.5)).tap()
        expectValue(plot, "已选 S5")
        let row = app.buttons["optics-surface-5"].firstMatch
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"),
                                             object: row)], timeout: 10)
        capture("OpticsSelected")
        app.segmentedControls.buttons["口径"].firstMatch.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'MEMA'"),
                                             object: row)], timeout: 12)
        XCTAssertTrue(row.isHittable)
        XCTAssertEqual(plot.value as? String, "已选 S5")
        capture("OpticsRaysAperture")
        rays.tap()
        let field = app.buttons["optics-rays-field-2"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        capture("OpticsFields")
        field.tap()
        expectValue(rays, "视场角 6°")
        let zoom = app.buttons["optics-zoom"].firstMatch
        zoom.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '恢复原始大小'"),
                                               object: zoom)], timeout: 10)
        capture("OpticsZoom")
        zoom.tap()
        rays.tap()
        let hide = app.buttons["optics-rays-off"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 10))
        hide.tap()
        expectValue(rays, "已隐藏")
        app.navigationBars.buttons["重新选择"].firstMatch.tap()
        XCTAssertTrue(app.buttons["optics-import"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(plot.waitForExistence(timeout: 10))
        expectValue(plot, "已选 S5")
    }
}
#endif
