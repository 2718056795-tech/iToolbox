import XCTest
@testable import ToolboxCore

final class OpticsDocumentTests: XCTestCase {
    private let lens = """
    VERS 240101
    MODE SEQ
    NAME 球面镜头
    UNIT MM X W X CM MR CPMM
    WAVM 1 0.5876 1
    PWAV 1
    ENPD 18
    SURF 0
      CURV 0.0 0 0 0 0 ""
      DISZ INFINITY
    SURF 1
      STOP
      COMM =1+2
      TYPE STANDARD
      CURV 1.25D-2 0 0 0
      GLAS N-BK7 0 0 1.5 40
      DIAM 12.5 0 0 0 1 ""
      DISZ 3
    SURF 2
      CURV -0.02
      DISZ -60
      GLAS MIRROR
      CONI -1
    """

    func testZemaxUnicodeFieldsAndExport() throws {
        for encoding: String.Encoding in [.utf16, .utf16LittleEndian, .utf16BigEndian, .utf8] {
            let data = try XCTUnwrap(lens.replacingOccurrences(of: "\n", with: "\r\n").data(using: encoding))
            let file = try OpticsDocument.read(data, extension: "ZMX")
            XCTAssertEqual(file.title, "球面镜头")
            XCTAssertEqual(file.unit, "mm")
            XCTAssertEqual(file.surfaces.count, 3)
            XCTAssertEqual(file.maxAperture, 12.5)
            XCTAssertEqual(file.primaryWavelength, 587.6)
            XCTAssertEqual(file.pupilDiameter, 18)
            XCTAssertEqual(file.surfaces[0].thickness, .infinity)
            XCTAssertEqual(file.surfaces[0].radius, .infinity)
            XCTAssertEqual(file.surfaces[1].radius, 80)
            XCTAssertTrue(file.surfaces[1].stop)
            XCTAssertEqual(file.surfaces[1].glass, "N-BK7")
            XCTAssertEqual(file.surfaces[2].conic, -1)
            XCTAssertEqual(file.surfaces[2].radius, -50)
            XCTAssertEqual(file.surfaces[2].thickness, -60)
            XCTAssertEqual(file.surfaces[2].glass, "MIRROR")
            XCTAssertEqual(file.warnings, [])
            let csv = String(decoding: file.csv(), as: UTF8.self)
            XCTAssertTrue(csv.hasPrefix("\u{feff}"))
            XCTAssertTrue(csv.contains("\"N-BK7\""))
            XCTAssertTrue(csv.contains("\"'=1+2\""))
        }
    }

    func testCodeVLiteralPrescriptionAndOverrides() throws {
        let seq = """
        RDM;LEN "VERSION 11"
        TITLE 'Double; Gauss! Lens' ! this does not close title
        DIM M;WL 656.3 &
        587.6 486.1;REF 2
        SO 0.0 1.e11
        S 59.5 5.25 'BK7_SCHOTT'
        CIR CLR 8; CIR EDG 10
        S -55 35
        SI 0 0
        STO S1
        THI S2 37.5
        GLA S1 N-BK7
        GO
        """
        let file = try OpticsDocument.read(Data(seq.utf8), extension: "seq")
        XCTAssertEqual(file.title, "Double; Gauss! Lens")
        XCTAssertEqual(file.primaryWavelength, 587.6)
        XCTAssertEqual(file.surfaces.count, 4)
        XCTAssertTrue(file.surfaces[1].stop)
        XCTAssertEqual(file.surfaces[1].radius, 59.5)
        XCTAssertEqual(file.surfaces[1].semiDiameter, 8)
        XCTAssertEqual(file.surfaces[1].glass, "N-BK7")
        XCTAssertEqual(file.surfaces[2].thickness, 37.5)
        XCTAssertEqual(file.surfaces[3].kind, "像面")
        XCTAssertEqual(file.warnings, [])
    }

    func testCurvatureModeAndSourcePagination() throws {
        let header = String(repeating: "! Lens prescription\n", count: 1000)
        let seq = header + "rdm n; dim i; so 0 1e12; s 0.02 4.2 refl; sto; con; k -1; si 0 0\n"
        let file = try OpticsDocument.read(Data(seq.utf8), extension: "SEQ")
        XCTAssertEqual(file.surfaces[1].radius, 50)
        XCTAssertEqual(file.surfaces[1].conic, -1)
        XCTAssertEqual(file.surfaces[1].glass, "refl")
        XCTAssertTrue(file.surfaces[1].stop)
        XCTAssertEqual(file.unit, "in")
        XCTAssertTrue(file.sourcePages[file.surfaces[1].sourcePage].contains("rdm n"))
        XCTAssertEqual(file.sourcePages.joined(), seq)
    }

    func testShortLivedPickerCopyAndSurfaceReferences() async throws {
        let data = "RDM Y;DIM M;SO 0 100;S 42 3;STO;SI 0 0;THI SO 70;CIR SS 10;RDY SI 50"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("Lens.seq.tmp")
        try data.write(to: original, atomically: true, encoding: .utf16)
        let item = ImportItem.picked(original, format: .optics)
        try FileManager.default.removeItem(at: original)
        let copy = try await item.copy(into: root)
        XCTAssertEqual(copy.name, "Lens.seq")
        let model = try OpticsDocument.read(Data(contentsOf: copy.url), extension: copy.url.pathExtension)
        XCTAssertEqual(model.surfaces[0].thickness, 70)
        XCTAssertEqual(model.surfaces[1].semiDiameter, 10)
        XCTAssertEqual(model.surfaces[2].radius, 50)
    }

    func testRejectNonDesignAndAmbiguousInputs() {
        for source in ["MODE NSC\nSURF 1\nCURV 1", "SURF 0\nSTOP", "SURF 1\nCURV nan\nDISZ d",
                       lens + "\nSURF 1", lens + "\0", "SURF 0\nDISZ 1\n" + String(repeating: "x", count: 32769)] {
            XCTAssertThrowsError(try OpticsDocument.read(Data(source.utf8), extension: "zmx"))
        }
        for source in ["", "IN demo.seq; GO", "S do not execute", "s 0 4; s1 1 5", "RDM unknown; S 10 5"] {
            XCTAssertThrowsError(try OpticsDocument.read(Data(source.utf8), extension: "seq"))
        }
        XCTAssertThrowsError(try OpticsDocument.read(Data(lens.utf8), extension: "zos"))
        XCTAssertThrowsError(try OpticsDocument.read(Data([0xff, 0xfe, 1]), extension: "zmx"))
        XCTAssertThrowsError(try OpticsDocument.read(Data(repeating: 0, count: 8_388_609), extension: "seq"))
    }
}
