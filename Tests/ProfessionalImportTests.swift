import Foundation
import XCTest
@testable import ToolboxCore

final class ProfessionalImportTests: XCTestCase {
    func testEngineeringFileFilters() throws {
        for ext in ["sTp", "STEP", "iges", "igs", "STL", "OBJ", "seq", "ZMX", "zos", "zip", "len", "txt"] {
            let url = URL(fileURLWithPath: "/model." + ext)
            let format: ImportFormat? = [ImportFormat.cad, .optics].first { $0.accepts(url) }
            switch ext {
            case "seq", "ZMX": XCTAssertEqual(format, .optics)
            case "zos", "zip", "len", "txt": XCTAssertNil(format)
            default: XCTAssertEqual(format, .cad)
            }
            if let format {
                XCTAssertEqual(format.megabyteLimit(for: url), format == .cad ? 24 : 8)
                XCTAssertEqual(try format.importName(for: url.appendingPathExtension("tmp")), url)
            }
        }
    }
}
