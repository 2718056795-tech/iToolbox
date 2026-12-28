#if targetEnvironment(simulator)
import XCTest

extension XCTestCase {
    @MainActor
    func choosePDFExport(in app: XCUIApplication, identifier: String, label: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        let started = app.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == %@ OR identifier == %@ OR label == %@",
            "pdf-export-progress", "pdf-output-detail", "无法完成操作"))
            .firstMatch
        chooseMenuAction(in: app, item: menuItem(in: app, identifier: identifier, label: label),
                         label: label, acknowledgement: started, file: file, line: line)
    }

    @MainActor
    func menuItem(in app: XCUIApplication, identifier: String, label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", identifier, label)).firstMatch
    }

    @MainActor
    func chooseMenuAction(in app: XCUIApplication, item: XCUIElement, label: String,
                          acknowledgement: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let name = "iToolbox-Menu-" + label
        func rowIsVisible() -> Bool {
            guard item.exists, item.isEnabled else { return false }
            let frame = item.frame
            return !frame.isEmpty && app.frame.contains(frame)
        }

        guard !acknowledgement.exists else {
            return failInteraction(in: app, name: name, reason: "点按「\(label)」前已有操作结果或进度",
                                   file: file, line: line)
        }
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true"),
            object: item)
        if XCTWaiter.wait(for: [ready], timeout: 8) == .completed {
            item.tap()
            if acknowledgement.waitForExistence(timeout: 4) { return }
        }
        if acknowledgement.exists { return }
        // The native popup may expose a stale hit point. Use the row's current
        // center once, while the same enabled row is still on screen.
        if rowIsVisible(), !acknowledgement.exists {
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        guard acknowledgement.waitForExistence(timeout: 6) else {
            let reason = rowIsVisible()
                ? "「\(label)」仍在菜单中，未出现操作进度或结果"
                : "「\(label)」的菜单项已不可见，未出现操作进度或结果"
            return failInteraction(in: app, name: name, reason: reason, file: file, line: line)
        }
    }

    @MainActor
    func failInteraction(in app: XCUIApplication, name: String, reason: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = name + "-Accessibility"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTFail(reason, file: file, line: line)
    }
}

final class PDFTests: XCTestCase {
    @MainActor
    private func launchWorkspace(appearance: Int) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-appearance", String(appearance), "-itb-pdf-fixture"]
        app.launch()
        let filesTab = app.tabBars.buttons["文件"].firstMatch
        XCTAssertTrue(filesTab.waitForExistence(timeout: 12))
        filesTab.tap()
        let tool = app.descendants(matching: .any)["tool-PDF 工具"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        revealDocumentItem(tool, in: app)
        XCTAssertTrue(tool.isHittable && tool.isEnabled)
        tool.tap()
        return app
    }

    @MainActor
    private func assertCurrentPDF(_ name: String, in app: XCUIApplication) {
        let source = app.descendants(matching: .any)["media-pdf-source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        XCTAssertEqual(source.label, name)
        XCTAssertEqual(app.segmentedControls.matching(identifier: "media-pdf-format").count, 1)
        XCTAssertFalse(app.buttons["media-files"].exists, "不得要求重新选择 PDF")
        XCTAssertFalse(app.buttons["document-files"].exists)
        // The page grid beneath the sheet has its own folder button.
        XCTAssertFalse(app.buttons.matching(identifier: "import-folder").allElementsBoundByIndex.contains { $0.isHittable })
    }

    /// Wait for the native popup to settle, then send exactly one input.
    /// An export after a second menu tap would mask a failed transition.
    @MainActor
    private func openImageExporter(in app: XCUIApplication) -> XCUIElement {
        let picker = app.segmentedControls["media-pdf-format"].firstMatch
        XCTAssertFalse(picker.exists)
        let item = menuItem(in: app, identifier: "pdf-export-images", label: "PDF 转图片")
        guard let point = settledPoint(item, in: app) else { return picker }
        point.tap()
        guard picker.waitForExistence(timeout: 15) else {
            failInteraction(in: app, name: "iToolbox-Menu-PDF 转图片",
                            reason: item.exists ? "单击后图片转换菜单未关闭" : "单击后未进入图片转换页")
            return picker
        }
        return picker
    }

    @MainActor
    func testDirectPDFImagesFromUneditedOriginalInLightMode() {
        let app = launchWorkspace(appearance: 1)
        let options = app.descendants(matching: .any)["pdf-export-options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        revealDocumentItem(options, in: app)
        options.tap()
        let picker = openImageExporter(in: app)
        assertCurrentPDF("山海手记.pdf", in: app)
        let jpg = picker.buttons["JPG"].firstMatch
        let ready = NSPredicate(format: "exists == true AND isEnabled == true AND isHittable == true")
        wait(for: [XCTNSPredicateExpectation(predicate: ready, object: jpg)], timeout: 15)
        jpg.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: jpg)],
             timeout: 10)
        let make = app.buttons["media-generate"].firstMatch
        revealDocumentItem(make, in: app)
        XCTAssertTrue(make.isEnabled)
        make.tap()
        for name in ["第001页.jpg", "第002页.jpg", "第003页.jpg"] {
            let preview = mediaPreview(name, in: app)
            revealDocumentItem(preview, in: app, timeout: 35)
            XCTAssertTrue(preview.isEnabled)
        }
        XCTAssertFalse(mediaPreview("第004页.jpg", in: app).exists)
        XCTAssertFalse(mediaPreview("第001页.png", in: app).exists)
        let share = app.buttons["media-share"].firstMatch
        revealDocumentItem(share, in: app, towardTop: true)
        XCTAssertTrue(share.isEnabled)
        let close = app.descendants(matching: .any)["pdf-output-close"].firstMatch
        XCTAssertTrue(close.isHittable && close.isEnabled)
        close.tap()
        let export = app.buttons["pdf-export"].firstMatch
        wait(for: [XCTNSPredicateExpectation(predicate: ready, object: export)], timeout: 10)
        XCTAssertEqual(export.label, "导出全部")
    }

    @MainActor
    func testRotateAndExportSecondPage() {
        let app = launchWorkspace(appearance: 2)

        func find(_ id: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: id == "pdf-output-detail" ? 35 : 10), "缺少 \(id)")
            return item
        }
        func tap(_ item: XCUIElement) {
            if !item.isHittable {
                if item.frame.midY < app.frame.midY { app.swipeDown() }
                else { app.swipeUp() }
            }
            XCTAssertTrue(item.isHittable && item.isEnabled, "无法操作 \(item.identifier)")
            item.tap()
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let second = find("pdf-page-2")
        tap(second)
        tap(find("pdf-rotate"))
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "90"),
                                                object: second)
        wait(for: [rotated], timeout: 6)
        let export = find("pdf-export")
        XCTAssertEqual(export.label, "导出所选")
        capture("iToolbox-PDF")
        // No previous PDF export or output sheet may prime this handoff.
        tap(find("pdf-export-options"))
        let picker = openImageExporter(in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 15))
        XCTAssertTrue(picker.buttons["PNG"].isSelected)
        assertCurrentPDF("选页-山海手记.pdf", in: app)
        let make = app.buttons["media-generate"].firstMatch
        let enabled = NSPredicate(format: "exists == true AND isEnabled == true")
        wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: make)], timeout: 20)
        revealDocumentItem(make, in: app)
        tap(make)
        let save = app.descendants(matching: .any)["images-save"].firstMatch
        revealDocumentItem(save, in: app, timeout: 35)
        tap(save)
        assertSavedMedia(["第001页.png"], receipt: .photos, in: app)
        capture("iToolbox-PDF-PNG")
        for (format, filename, previous) in [("JPG", "第001页.jpg", "第001页.png"), ("长图", "长图.png", "第001页.jpg")] {
            let option = picker.buttons[format].firstMatch
            revealDocumentItem(option, in: app, towardTop: true)
            tap(option)
            let chosen = NSPredicate(format: "selected == true")
            // A segmented tap can land while the form is still settling.
            // The later checks still require the new format and a cleared result.
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: option)],
                              timeout: 4) != .completed {
                revealDocumentItem(option, in: app, towardTop: true)
                tap(option)
            }
            wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: option)], timeout: 12)
            // Check the output end of the Form. Scrolling up to the picker
            // alone can remove offscreen rows from the accessibility tree.
            revealDocumentItem(make, in: app, towardTop: true)
            app.swipeUp()
            XCTAssertFalse(app.buttons["media-share"].firstMatch.exists)
            XCTAssertFalse(app.descendants(matching: .any)["images-saved"].firstMatch.exists)
            XCTAssertFalse(app.descendants(matching: .any)["images-save"].firstMatch.exists)
            XCTAssertFalse(mediaPreview(previous, in: app).exists)
            XCTAssertEqual(app.buttons.matching(identifier: "media-preview").count, 0)
            revealDocumentItem(make, in: app, towardTop: true)
            tap(make)
            let preview = mediaPreview(filename, in: app)
            revealDocumentItem(preview, in: app, timeout: 35)
            XCTAssertEqual(app.buttons.matching(identifier: "media-preview").count, 1)
            XCTAssertTrue(preview.isEnabled)
            let share = app.buttons["media-share"].firstMatch
            revealDocumentItem(share, in: app, towardTop: true)
            XCTAssertTrue(share.isEnabled)
            capture("iToolbox-PDF-" + (format == "JPG" ? "JPG" : "Long"))
        }
        tap(find("pdf-output-close"))
        let back = NSPredicate(format: "exists == true AND isHittable == true AND isEnabled == true")
        wait(for: [XCTNSPredicateExpectation(predicate: back, object: export)], timeout: 10)
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue((second.value as? String)?.contains("90") == true, "导出不得重置旋转与选页")
        XCTAssertTrue((second.value as? String)?.contains("已选") == true)
        XCTAssertEqual(find("pdf-export").label, "导出所选")

        tap(export)
        XCTAssertEqual(find("pdf-output-detail").label, "合并.pdf")
        XCTAssertTrue(find("pdf-share").isEnabled)
        capture("iToolbox-PDF-Export")
        tap(find("pdf-output-close"))
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                              object: app.descendants(matching: .any)["pdf-output-detail"].firstMatch)
        wait(for: [closed], timeout: 10)
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue((second.value as? String)?.contains("90") == true, "导出不得重置旋转与选页")
        XCTAssertEqual(find("pdf-export").label, "导出所选")
    }
}
#endif
