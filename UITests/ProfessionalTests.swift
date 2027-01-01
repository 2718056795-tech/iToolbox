#if targetEnvironment(simulator)
import XCTest
import UIKit

final class CADAndOpticsTests: XCTestCase {
    @MainActor
    private func enter(_ tool: String, fixture: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", fixture]
        // Capture both appearances without changing the user's saved setting.
        if fixture.hasPrefix("-itb-optics-") || fixture == "-itb-cad-fixture" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        }
        if fixture == "-itb-optics-fixture" || fixture == "-itb-cad-fixture" {
            app.launchArguments += ["-appearance", "2"]
        }
        if fixture == "-itb-optics-rays-fixture" { app.launchArguments += ["-appearance", "1"] }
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

    // Files is a system extension. Its first accessibility snapshot can
    // arrive well after the app has presented it on a cold simulator.
    @MainActor
    private func filesCancel(in app: XCUIApplication, stage: String) -> XCUIElement {
        let cancel = app.navigationBars.buttons.matching(NSPredicate(
            format: "label IN %@", ["取消", "Cancel", "关闭", "Close"] as NSArray)).firstMatch
        let enabled = NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true")
        let ready = XCTNSPredicateExpectation(predicate: enabled, object: cancel)
        if XCTWaiter.wait(for: [ready], timeout: 45) != .completed {
            capture(stage + "-Files-Failure")
            XCTFail("未出现可操作的系统文件选择器")
        }
        return cancel
    }

    // Compare the middle of the viewport. Movement of the navigation bar
    // or of the XYZ compass alone must not count as rotating the assembly.
    @MainActor
    private func sample(_ viewport: XCUIElement) -> [UInt8] {
        guard let source = viewport.screenshot().image.cgImage else { return [] }
        let w = CGFloat(source.width), h = CGFloat(source.height)
        guard let crop = source.cropping(to: CGRect(x: w * 0.24, y: h * 0.20,
                                                   width: w * 0.52, height: h * 0.60)) else { return [] }
        var bytes = [UInt8](repeating: 0, count: 96 * 72)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 96, height: 72, bitsPerComponent: 8,
                                    bytesPerRow: 96, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(crop, in: CGRect(x: 0, y: 0, width: 96, height: 72))
        }
        return bytes
    }

    @MainActor
    private func rendered(_ viewport: XCUIElement, like reference: [UInt8]? = nil,
                          unlike other: [UInt8]? = nil) -> [UInt8] {
        func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
            zip(a, b).filter { abs(Int($0.0) - Int($0.1)) > 10 }.count
        }
        // The model data and selected tab can change before WebKit paints.
        // Wait for two stable nonblank frames without repeating any gestures.
        let limit = Date().addingTimeInterval(12)
        var previous = [UInt8]()
        repeat {
            let pixels = sample(viewport)
            if !pixels.isEmpty, pixels.count == previous.count,
               Int(pixels.max() ?? 0) - Int(pixels.min() ?? 0) > 30,
               difference(previous, pixels) <= 20,
               other.map({ difference($0, pixels) > 80 }) ?? true,
               reference.map({ difference($0, pixels) <= 40 }) ?? true {
                return pixels
            }
            previous = pixels
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        } while Date() < limit
        capture("CAD-Render-Failure")
        XCTFail("模型中央没有稳定显示预期画面")
        return previous
    }

    @MainActor
    func testReadStepAndIsolateLens() {
        let app = enter("3D 文件", fixture: "-itb-cad-fixture")
        let items = app.descendants(matching: .any)
        let loaded = items.matching(NSPredicate(format: "identifier == 'cad-parts' OR identifier == 'import-error'")).firstMatch
        XCTAssertTrue(loaded.waitForExistence(timeout: 140))
        XCTAssertEqual(loaded.identifier, "cad-parts", loaded.label)
        let viewport = app.webViews.firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 12))
        let initial = rendered(viewport)
        capture("CAD")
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
        let isolated = rendered(viewport, unlike: initial)
        capture("CAD-Lens")
        let change = app.navigationBars.buttons["更换文件"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        change.tap()
        let cancel = filesCancel(in: app, stage: "CAD-Replace")
        XCTAssertFalse(items["import-select-directory"].firstMatch.exists)
        cancel.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"),
                                             object: all)], timeout: 12)
        XCTAssertTrue(size.label.contains("36"), "取消更换文件后应保留当前零件与尺寸")
        all.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: all)], timeout: 10)

        let solid = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "cad-mode-solid", "实体")).firstMatch
        let wireframe = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "cad-mode-wireframe", "线框")).firstMatch
        XCTAssertTrue(solid.waitForExistence(timeout: 10))
        if !solid.isHittable || !wireframe.isHittable {
            let details = app.scrollViews.containing(.any, identifier: "cad-size").firstMatch
            XCTAssertTrue(details.isHittable)
            details.swipeUp()
        }
        XCTAssertTrue(solid.isHittable && wireframe.isHittable)
        XCTAssertTrue(solid.isSelected)
        XCTAssertFalse(wireframe.isSelected)
        let filled = rendered(viewport, unlike: isolated)

        let center = CGVector(dx: 0.5, dy: 0.5)
        let solidCenter = solid.coordinate(withNormalizedOffset: center)
        let wireframeCenter = wireframe.coordinate(withNormalizedOffset: center)
        let selected = NSPredicate(format: "isSelected == true")
        // Match the optics check: drag to the other segment and release
        // there. A flick on a system picker can spring back to its origin.
        solidCenter.press(forDuration: 0.2, thenDragTo: wireframeCenter,
                          withVelocity: .slow, thenHoldForDuration: 0.3)
        wait(for: [XCTNSPredicateExpectation(predicate: selected, object: wireframe)], timeout: 10)
        XCTAssertFalse(solid.isSelected)
        let outline = rendered(viewport, unlike: filled)
        capture("CAD-Glass-Wireframe")

        wireframeCenter.press(forDuration: 0.2, thenDragTo: solidCenter,
                              withVelocity: .slow, thenHoldForDuration: 0.3)
        wait(for: [XCTNSPredicateExpectation(predicate: selected, object: solid)], timeout: 10)
        XCTAssertFalse(wireframe.isSelected)
        _ = rendered(viewport, like: filled, unlike: outline)
        capture("CAD-Glass-Solid")

        wireframe.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: selected, object: wireframe)], timeout: 10)
        _ = rendered(viewport, like: outline, unlike: filled)
        solid.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: selected, object: solid)], timeout: 10)
        XCTAssertFalse(wireframe.isSelected)
        _ = rendered(viewport, like: filled, unlike: outline)
    }

    @MainActor
    func testDragStepAndToggleIndependentLayers() {
        let app = enter("3D 文件", fixture: "-itb-beam-fixture")
        let items = app.descendants(matching: .any)
        let layers = app.buttons["cad-layers"].firstMatch
        XCTAssertTrue(layers.waitForExistence(timeout: 140))
        let viewport = app.webViews.firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 12))
        let rays = items["cad-rays"].firstMatch
        XCTAssertTrue(rays.waitForExistence(timeout: 10))
        XCTAssertTrue(rays.label.contains("12"), rays.label)

        func changed(from previous: [UInt8]) -> [UInt8] {
            for _ in 0..<6 {
                let next = sample(viewport)
                let difference = zip(previous, next).filter { abs(Int($0.0) - Int($0.1)) > 10 }.count
                if difference > 80 { return next }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
            }
            XCTFail("视图中央的模型未变化")
            return previous
        }
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            viewport.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        var initial = sample(viewport)
        // The web view and ray count can appear before the canvas has painted.
        let painted = Date().addingTimeInterval(12)
        while Int(initial.max() ?? 0) - Int(initial.min() ?? 0) <= 30, Date() < painted {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            initial = sample(viewport)
        }
        XCTAssertGreaterThan(Int(initial.max() ?? 0) - Int(initial.min() ?? 0), 30)
        capture("CAD-Beam")
        point(0.36, 0.5).press(forDuration: 0.1, thenDragTo: point(0.68, 0.5))
        XCTAssertTrue(layers.exists)
        let turned = changed(from: initial)
        capture("CAD-Horizontal")
        point(0.5, 0.65).press(forDuration: 0.1, thenDragTo: point(0.5, 0.32))
        let tilted = changed(from: turned)
        XCTAssertFalse(app.buttons["cad-all"].exists)
        layers.tap()
        let only = app.buttons["cad-rays-only"].firstMatch
        XCTAssertTrue(only.waitForExistence(timeout: 12))
        capture("CAD-Layers")
        only.tap()
        let done = app.buttons["cad-layers-done"].firstMatch
        done.tap()
        let restore = app.buttons["cad-restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 12))
        XCTAssertEqual(layers.value as? String, "已隐藏 3 项")
        let lines = changed(from: tilted)
        capture("CAD-RaysOnly")
        layers.tap()
        let show = app.buttons["cad-show-all"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 10))
        show.tap()
        done.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '全部显示'"),
                                              object: layers)], timeout: 10)
        _ = changed(from: lines)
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

        let cancel = filesCancel(in: app, stage: "CAD-Hosted")
        XCTAssertFalse(items["import-select-directory"].firstMatch.exists)
        XCTAssertFalse(items["import-select-direct"].firstMatch.exists)
        capture("CAD-Hosted-Files")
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
        let aperture = app.buttons["口径"].firstMatch
        let prescription = app.buttons["处方"].firstMatch
        XCTAssertTrue(aperture.waitForExistence(timeout: 10))
        let shape = app.buttons["面型"].firstMatch
        XCTAssertGreaterThanOrEqual(prescription.frame.height, 28)
        XCTAssertEqual(prescription.frame.width, aperture.frame.width, accuracy: 1)
        XCTAssertEqual(aperture.frame.width, shape.frame.width, accuracy: 1)
        XCTAssertTrue(prescription.isSelected)
        aperture.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'DIAM'"),
                                             object: item)], timeout: 12)
        let radii = item.value as? String ?? ""
        XCTAssertTrue(radii.contains("DIAM） 10") && radii.contains("CLAP / FLAP） 11")
                      && radii.contains("MEMA） 12"), radii)
        capture("OpticsAperture")
        shape.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'STANDARD'"),
                                             object: item)], timeout: 12)
        capture("OpticsGlassShape")
        prescription.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'N-BK7'"),
                                             object: item)], timeout: 12)
        let range = items["optics-section-range"].firstMatch
        XCTAssertTrue(range.waitForExistence(timeout: 10))
        XCTAssertEqual(range.value as? String, "镜组")
        let rayOptions = app.buttons["optics-rays"].firstMatch
        let zoom = app.buttons["optics-zoom"].firstMatch
        XCTAssertTrue(rayOptions.waitForExistence(timeout: 5))
        XCTAssertTrue(zoom.waitForExistence(timeout: 5))
        func checkHeader() {
            // This standard-size fixture used to wrap both Chinese titles
            // despite having spare width between the title and buttons.
            let (r, f, z) = (range.frame, rayOptions.frame, zoom.frame)
            XCTAssertGreaterThanOrEqual(r.width, 78)
            XCTAssertGreaterThanOrEqual(f.width, 70)
            XCTAssertGreaterThanOrEqual(z.height, 44)
            XCTAssertEqual(f.height, z.height, accuracy: 1)
            XCTAssertEqual(r.height, z.height, accuracy: 1)
            XCTAssertEqual(r.midY, z.midY, accuracy: 1)
            XCTAssertEqual(f.midY, z.midY, accuracy: 1)
            XCTAssertLessThanOrEqual(r.maxX, f.minX)
            XCTAssertLessThanOrEqual(f.maxX, z.minX)
        }
        checkHeader()
        let initialRowY = range.frame.midY
        capture("Optics")
        range.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "全范围"),
                                             object: range)], timeout: 15)
        checkHeader()
        XCTAssertEqual(range.frame.midY, initialRowY, accuracy: 1)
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

        let originalWidth = item.frame.width
        XCTAssertGreaterThan(originalWidth, 0)
        let center = CGVector(dx: 0.5, dy: 0.5)
        let prescriptionCenter = prescription.coordinate(withNormalizedOffset: center)
        let apertureCenter = aperture.coordinate(withNormalizedOffset: center)
        XCTAssertTrue(prescription.isHittable && prescription.isSelected)
        // The system segmented control commits the new column when the drag
        // ends on the destination segment. A short lift can leave 处方 selected.
        prescriptionCenter.press(forDuration: 0.2, thenDragTo: apertureCenter,
                                 withVelocity: .slow, thenHoldForDuration: 0.3)
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", radii),
                                             object: item)], timeout: 12)
        XCTAssertTrue(aperture.isSelected)
        XCTAssertFalse(prescription.isSelected)
        XCTAssertTrue(item.isSelected)
        XCTAssertEqual(section.value as? String, "已选 S2")
        XCTAssertEqual(item.frame.width, originalWidth, accuracy: 1)
        capture("OpticsGlassAperture")

        XCTAssertTrue(aperture.isHittable && prescription.isHittable)
        apertureCenter.press(forDuration: 0.2, thenDragTo: prescriptionCenter,
                             withVelocity: .slow, thenHoldForDuration: 0.3)
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                             object: item)], timeout: 12)
        XCTAssertTrue(prescription.isSelected)
        XCTAssertFalse(aperture.isSelected)
        XCTAssertTrue(item.isSelected)
        XCTAssertEqual(section.value as? String, "已选 S2")
        XCTAssertEqual(item.frame.width, originalWidth, accuracy: 1)
        capture("OpticsGlassPrescription")

        XCTAssertFalse(app.buttons["原文"].firstMatch.exists)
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
        let shownFrame = rays.frame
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
        app.buttons["口径"].firstMatch.tap()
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
        XCTAssertEqual(rays.frame.width, shownFrame.width, accuracy: 1)
        XCTAssertEqual(rays.frame.midX, shownFrame.midX, accuracy: 1)
        app.navigationBars.buttons["重新选择"].firstMatch.tap()
        XCTAssertTrue(app.buttons["optics-import"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(plot.waitForExistence(timeout: 10))
        expectValue(plot, "已选 S5")
    }
}
#endif
