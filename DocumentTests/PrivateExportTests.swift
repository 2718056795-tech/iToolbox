#if os(iOS) && !targetEnvironment(simulator)
import Foundation
import UIKit
import XCTest
@testable import iToolbox

/// Real file protection is a device assertion. The Simulator cannot exercise
/// a passcode lock. Use a fresh folder outside DocumentDisk's protected root.
final class PrivateExportTests: XCTestCase {
    private func check(_ file: URL, line: UInt = #line) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        let value = (attrs[.protectionKey] as? FileProtectionType)?.rawValue ?? (attrs[.protectionKey] as? String)
        XCTAssertEqual(value, FileProtectionType.complete.rawValue, line: line)
    }

    @MainActor func testSpreadsheetAndSlideExportsRequestCompleteFileProtection() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [["ID"], ["000123"]])
        let csv = dir.appendingPathComponent("test.csv")
        _ = try table.stageCSV(at: csv, preserveSpelling: true)
        try check(csv)
        try check(ExcelWorkbook.write([table], into: dir, textColumns: [0]))
        let file = dir.appendingPathComponent("test.pptx")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { renderer in
            UIColor.systemIndigo.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let pixels = try XCTUnwrap(image.cgImage)
        let jpeg = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
        try PagePresentation.write(to: file, count: 1) { _ in
            let inProgress = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension.isEmpty }
            XCTAssertEqual(inProgress.count, 1)
            try self.check(XCTUnwrap(inProgress.first))
            return .init(jpeg: jpeg, width: pixels.width, height: pixels.height)
        }
        try check(file)
    }
}
#endif
