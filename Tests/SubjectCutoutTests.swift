#if canImport(Vision)
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ToolboxCore

/// These tests supply coverage, not Vision results. They verify the actual
/// compositor and PNG bytes independently of on-device model availability.
final class SubjectCutoutTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func bitmap(width: Int, height: Int) throws -> CGContext {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        return try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 4 * width, space: space, bitmapInfo: info))
    }

    private func green(width: Int = 3, height: Int = 1, alpha: CGFloat = 1) throws -> CGImage {
        let context = try bitmap(width: width, height: height)
        context.setFillColor(red: 0, green: 1, blue: 0, alpha: alpha)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func mask(_ values: [UInt8] = [0, 128, 255]) -> CIImage {
        let rgba = values.flatMap { [$0, $0, $0, UInt8.max] }
        return CIImage(bitmapData: Data(rgba), bytesPerRow: rgba.count, size: CGSize(width: values.count, height: 1),
                       format: .RGBA8, colorSpace: nil)
    }

    private func pixels(_ url: URL) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let type = try XCTUnwrap(CGImageSourceGetType(source))
        XCTAssertEqual(type as String, UTType.png.identifier)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 3)
        XCTAssertEqual(image.height, 1)
        let context = try bitmap(width: 3, height: 1)
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: 3, height: 1))
        let data = try XCTUnwrap(context.data)
        return withExtendedLifetime(context) {
            Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 12))
        }
    }

    func testMasksKeepSoftEdgesAndFlattenColorBackgrounds() throws {
        let folder = try directory()
        let samples: [(SubjectBackground, [UInt8])] = [
            (.clear, [0, 0, 0, 0]), (.white, [255, 255, 255, 255]),
            (.red, [255, 0, 0, 255]), (.blue, [0, 0, 255, 255])
        ]
        for (background, expected) in samples {
            let file = folder.appendingPathComponent(background.rawValue + ".png")
            try SubjectCutout.save(green(), mask: mask(), background: background, to: file)
            let data = try pixels(file)
            XCTAssertEqual(Array(data.prefix(4)), expected)
            XCTAssertEqual(Array(data.suffix(4)), [0, 255, 0, 255])
            XCTAssertEqual(Int(data[7]), background == .clear ? 128 : 255, accuracy: 1)
        }
    }

    func testOriginalAlphaIsMultipliedBeforeBackgroundFill() throws {
        let folder = try directory()
        let clear = folder.appendingPathComponent("透明.png")
        let solid = folder.appendingPathComponent("白色.png")
        let image = try green(alpha: 0.5)
        try SubjectCutout.save(image, mask: mask(), background: .clear, to: clear)
        try SubjectCutout.save(image, mask: mask(), background: .white, to: solid)
        let transparent = try pixels(clear)
        XCTAssertEqual(Int(transparent[7]), 64, accuracy: 2)
        XCTAssertEqual(Int(transparent[11]), 128, accuracy: 1)
        XCTAssertEqual(try pixels(solid)[11], 255)
    }

    func testUniformAndMisalignedMasksCannotPublishTheOriginal() throws {
        let folder = try directory()
        let url = folder.appendingPathComponent("结果.png")
        let image = try green()
        for invalid in [mask([0, 0, 0]), mask([255, 255, 255]), mask([128, 128, 128]), mask([0, 255])] {
            XCTAssertThrowsError(try SubjectCutout.save(image, mask: invalid, background: .white, to: url))
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        try Data("原件".utf8).write(to: url)
        XCTAssertThrowsError(try SubjectCutout.save(image, mask: mask(), background: .clear, to: url))
        XCTAssertEqual(try Data(contentsOf: url), Data("原件".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["结果.png"])
    }

    func testImageIOOrientsAndBoundsDecodeBeforeRecognition() throws {
        for (width, height) in [(4032, 3024), (6000, 8000), (10_000, 10_000), (9161, 4231)] {
            let edge = try SubjectCutout.thumbnailEdge(width: width, height: height)
            let ratio = Double(min(width, height)) / Double(max(width, height))
            XCTAssertLessThanOrEqual(edge, 4096)
            XCTAssertLessThanOrEqual(edge * Int(ceil(Double(edge) * ratio)), 12_000_000)
        }
        XCTAssertThrowsError(try SubjectCutout.thumbnailEdge(width: .max, height: .max))
        XCTAssertThrowsError(try SubjectCutout.thumbnailEdge(width: 12, height: 0))
        let folder = try directory()
        func loadJPEG(_ width: Int, _ height: Int, orientation: Int) throws -> CGImage {
            let url = folder.appendingPathComponent("\(width).jpg")
            let sink = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(sink, try green(width: width, height: height),
                                       [kCGImagePropertyOrientation: orientation] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(sink))
            return try SubjectCutout.load(url)
        }
        let rotated = try loadJPEG(48, 32, orientation: 6)
        XCTAssertEqual(rotated.width, 32)
        XCTAssertEqual(rotated.height, 48)
        let wide = try loadJPEG(5000, 40, orientation: 1)
        XCTAssertLessThanOrEqual(wide.width, 4096)
        XCTAssertGreaterThan(wide.width, wide.height)
    }

    func testInvalidInputAndCancellationLeaveNoFiles() async throws {
        let folder = try directory()
        let url = folder.appendingPathComponent("原图.jpg")
        let result = folder.appendingPathComponent("结果.png")
        try Data("无法解码".utf8).write(to: url)
        XCTAssertThrowsError(try SubjectCutout.write(url, background: .clear, to: result))
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try SubjectCutout.write(url, background: .blue, to: result)
        }
        do { try await job.value; XCTFail("取消后不应执行识别") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["原图.jpg"])
    }
}
#endif
