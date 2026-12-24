import Foundation
import XCTest
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
@testable import ToolboxCore

final class ProfessionalImportTests: XCTestCase {
    func testEngineeringFileFilters() throws {
        for ext in ["sTp", "STEP", "iges", "igs", "STL", "OBJ", "seq", "ZMX", "zos", "zip", "len", "txt"] {
            let url = URL(fileURLWithPath: "/model." + ext)
            let format: ImportFormat? = [ImportFormat.cad, .zemax, .codeV].first { $0.accepts(url) }
            switch ext {
            case "seq": XCTAssertEqual(format, .codeV)
            case "ZMX": XCTAssertEqual(format, .zemax)
            case "zos", "zip", "len", "txt": XCTAssertNil(format)
            default: XCTAssertEqual(format, .cad)
            }
            if let format {
                XCTAssertEqual(format.megabyteLimit(for: url), format == .cad ? 24 : 8)
                XCTAssertEqual(try format.importName(for: url.appendingPathExtension("tmp")), url)
            }
        }
    }

    func testOneFolderCanSwitchBetweenOpticalFormatsWithoutReadingOtherFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["广角.ZMX", "镜头.sEq", "设计.zmx.pdf", "说明.txt", "镜筒.step", "变焦.SEQ.tmp", "隐藏.zos", ".隐藏.zmx"]
        for name in files { try Data([42]).write(to: root.appendingPathComponent(name)) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("目录.zmx"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("链接.seq"),
                                                   withDestinationURL: root.appendingPathComponent("说明.txt"))
        let folder = FilteredFolder(url: root)
        XCTAssertEqual(try folder.files(matching: .zemax).map(\.lastPathComponent), ["广角.ZMX"])
        XCTAssertEqual(try folder.files(matching: .codeV).map(\.lastPathComponent), ["镜头.sEq"])
        XCTAssertEqual(try folder.files(matching: .pdf).map(\.lastPathComponent), ["设计.zmx.pdf"])
        XCTAssertEqual(try folder.files(matching: .cad).map(\.lastPathComponent), ["镜筒.step"])
        XCTAssertEqual(try folder.files(matching: .zemax).map(\.lastPathComponent), ["广角.ZMX"])
    }

    func testWidePickerDoesNotOverrideSelectedOpticalFormat() throws {
        for (format, allowed, blocked) in [(ImportFormat.zemax, "ZMX", "seq"), (.codeV, "SEQ", "zmx")] {
            let expected = URL(fileURLWithPath: "/A." + allowed)
            XCTAssertEqual(try format.importName(for: expected.appendingPathExtension("temp")), expected)
            for name in ["A." + blocked, "A." + blocked + ".tmp", "A.zos", "A.len", "A.zmx.pdf", "A.txt", "A"] {
                XCTAssertThrowsError(try format.importName(for: URL(fileURLWithPath: "/" + name)))
            }
        }
    }

    #if canImport(UniformTypeIdentifiers)
    func testPasteDoesNotRenameCodeVAsZemax() async throws {
        let provider = NSItemProvider()
        provider.suggestedName = "镜头.seq"
        let type = try XCTUnwrap(ImportFormat.zemax.contentTypes.first)
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { send in
            send(Data("lens".utf8), nil)
            return nil
        }
        let paste = ImportItem.pasted(provider, format: .zemax)
        do {
            _ = try await paste.copy(into: FileManager.default.temporaryDirectory)
            XCTFail("SEQ must not be renamed as ZMX")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(".zmx"))
        }
    }

    func testFilePickerUsesSpecificAndDisjointOpticalTypes() throws {
        let zemax = ImportFormat.zemax.contentTypes
        let codeV = ImportFormat.codeV.contentTypes
        XCTAssertTrue(zemax.contains(try XCTUnwrap(UTType(filenameExtension: "zmx"))))
        XCTAssertTrue(codeV.contains(try XCTUnwrap(UTType(filenameExtension: "seq"))))
        XCTAssertTrue(Set(zemax).isDisjoint(with: codeV))
        for types in [zemax, codeV] {
            XCTAssertEqual(Set(types).count, types.count)
            for broad in [UTType.item, .data, .content, .text, .plainText, .folder, .pdf, .image] {
                XCTAssertFalse(types.contains(broad))
            }
        }
    }
    #endif
}
