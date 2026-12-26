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

    func testZemaxUnicodeFields() throws {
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
            XCTAssertFalse(file.surfaces[1].isModelGlass)
            XCTAssertEqual(file.surfaces[1].refractiveIndex, 1.5)
            XCTAssertEqual(file.surfaces[1].abbeNumber, 40)
            XCTAssertEqual(file.surfaces[2].conic, -1)
            XCTAssertEqual(file.surfaces[2].radius, -50)
            XCTAssertEqual(file.surfaces[2].thickness, -60)
            XCTAssertEqual(file.surfaces[2].glass, "MIRROR")
            XCTAssertEqual(file.warnings, [])
            XCTAssertTrue(file.surfaces[0].isObject)
            XCTAssertTrue(file.surfaces[2].isImage)
            XCTAssertEqual(file.surfaces[1].label, "=1+2")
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
        XCTAssertNil(file.surfaces[1].circularSemiDiameter)
        XCTAssertEqual(file.surfaces[1].effectiveSemiDiameter, 8)
        XCTAssertEqual(file.surfaces[1].mechanicalSemiDiameter, 10)
        XCTAssertEqual(file.surfaces[1].glass, "N-BK7")
        XCTAssertEqual(file.surfaces[2].thickness, 37.5)
        XCTAssertEqual(file.surfaces[3].kind, "像面")
        XCTAssertEqual(file.warnings, [])
    }

    func testZemaxClearAperturesAndMechanicalEdgesUseSeparateFields() throws {
        let source = """
        MODE SEQ
        UNIT CM
        SURF 0
          CURV 0
          DISZ INF
        SURF 1
          CURV .03
          DISZ 3
          CLAP 0 12 0
          DIAM 8 1 0 0 1 ""
          MEMA 14 0 0 0 1 ""
        SURF 2
          CURV -.03
          DISZ 5
          DIAM 12
          CLAP 0 8 0
        SURF 3
          CURV 0
          DISZ 1
          FLAP 0 9 0
        SURF 4
          CURV 0
          DISZ 1
          DIAM 0
          MEMA 7
        SURF 5
          CURV 0
        """
        let file = try OpticsDocument.read(Data(source.utf8), extension: "zmx")
        XCTAssertEqual(file.unit, "cm")
        XCTAssertEqual(file.surfaces[1].semiDiameter, 8)
        XCTAssertEqual(file.surfaces[1].circularSemiDiameter, 12)
        XCTAssertEqual(file.surfaces[1].effectiveSemiDiameter, 12)
        XCTAssertEqual(file.surfaces[1].mechanicalSemiDiameter, 14)
        XCTAssertEqual(file.surfaces[2].semiDiameter, 12)
        XCTAssertEqual(file.surfaces[2].effectiveSemiDiameter, 8)
        XCTAssertNil(file.surfaces[2].mechanicalSemiDiameter)
        XCTAssertNil(file.surfaces[3].semiDiameter)
        XCTAssertEqual(file.surfaces[3].effectiveSemiDiameter, 9)
        XCTAssertEqual(file.surfaces[4].semiDiameter, 0)
        XCTAssertNil(file.surfaces[4].effectiveSemiDiameter)
        XCTAssertEqual(file.surfaces[4].mechanicalSemiDiameter, 7)
    }

    func testZemaxComplexAperturesRetainTableDataWithoutInventingCircularOpenings() throws {
        for aperture in ["CLAP 2 8 0", "CLAP 0 8 0\n  OBDC 0 -2", "OBSC 0 2 0", "SPID 2 4 0", "USAP profile.UDA"] {
            let source = "MODE SEQ\nUNIT MM\nSURF 0\nCURV 0\nDISZ INF\nSURF 1\nCURV .05\nDISZ 5\nDIAM 12\n"
                + aperture + "\nSURF 2\nCURV 0"
            let file = try OpticsDocument.read(Data(source.utf8), extension: "zmx")
            XCTAssertTrue(file.surfaces[1].hasUnsupportedAperture, aperture)
            XCTAssertEqual(file.surfaces[1].semiDiameter, 12, aperture)
            XCTAssertNil(file.surfaces[1].effectiveSemiDiameter, aperture)
        }
    }

    func testCodeVCircularApertureQualifiersAndOffsets() throws {
        let source = """
        RDM Y; DIM I
        SO 0 INF; S 12 3; S -12 5; S 0 10; SI 0 0
        CIR EDG S1 .75
        CIR S2 L'Clear A' CLR .5; CIR EDG S2 .6; ADX CLR S2 0
        CIR CLR S2 Z2 .9
        CIR S3 1; CIR S3 OBS L'Block A' .2
        CIG SI .5 0 -.2 0
        """
        let file = try OpticsDocument.read(Data(source.utf8), extension: "seq")
        XCTAssertEqual(file.unit, "in")
        XCTAssertNil(file.surfaces[1].semiDiameter)
        XCTAssertNil(file.surfaces[1].effectiveSemiDiameter)
        XCTAssertEqual(file.surfaces[1].mechanicalSemiDiameter, 0.75)
        XCTAssertEqual(file.surfaces[2].effectiveSemiDiameter, 0.5)
        XCTAssertEqual(file.surfaces[2].mechanicalSemiDiameter, 0.6)
        XCTAssertFalse(file.surfaces[2].hasUnsupportedAperture)
        XCTAssertTrue(file.surfaces[3].hasUnsupportedAperture)
        XCTAssertEqual(file.surfaces[3].semiDiameter, 1)
        XCTAssertNil(file.surfaces[3].effectiveSemiDiameter)
        XCTAssertTrue(file.surfaces[4].hasUnsupportedAperture)
        XCTAssertNil(file.surfaces[4].effectiveSemiDiameter)
    }

    func testEvenAsphereCoefficientsUseTheCorrectPowers() throws {
        let zemax = """
        MODE SEQ
        UNIT MM
        SURF 0
          CURV 0
          DISZ INF
        SURF 1
          PARM 3 -3.0D-6
          TYPE EVENASPH
          PARM 1 .001
          CURV .05
          DISZ 3
        SURF 2
          TYPE EVENASPH
          PARM 9 1
          CURV -.05
          DISZ 3
        SURF 3
          CURV 0
        """
        let zmx = try OpticsDocument.read(Data(zemax.utf8), extension: "zmx")
        XCTAssertEqual(zmx.surfaces[1].evenAsphereCoefficients, [0.001, 0, -0.000003])
        XCTAssertFalse(zmx.surfaces[1].hasUnsupportedShape)
        XCTAssertTrue(zmx.surfaces[2].hasUnsupportedShape)

        let codeV = """
        RDM Y; DIM M; SO 0 INF; S 25 3; ASP; K -1
        A 1D-5; C&
          -1e-9; J 1e-20; CUF 0
        S -25 4; XTO; SI 0 0
        """
        let seq = try OpticsDocument.read(Data(codeV.utf8), extension: "seq")
        XCTAssertEqual(seq.surfaces[1].evenAsphereCoefficients, [0, 1e-5, 0, -1e-9, 0, 0, 0, 0, 0, 1e-20])
        XCTAssertFalse(seq.surfaces[1].hasUnsupportedShape)
        XCTAssertTrue(seq.surfaces[2].hasUnsupportedShape)
    }

    func testZemaxFieldColumnsAndSavedGlassData() throws {
        let source = """
        MODE SEQ
        UNIT MM
        GCAT SCHOTT "OHARA"
        XFLN 1 2
        XFLN 3 0 0
        YFLD -1 0 1 0 0
        VDXN 0 0 .1
        VDYN 0 -.1 .2
        VCXN 0 .2 .3
        VCYN 0 .3 .4 0 0
        VANN 0 0 5
        FTYP 2 0 3 1 0 0 0
        SURF 0
          CURV 0
          DISZ INF
        SURF 1
          CURV .1
          DISZ 1
          GLAS MODEL 1 0 1.523 0 0 0
        SURF 2
          CURV -.1
          DISZ 2
          GLAS MIRROR 0 0 1 0
        SURF 3
          CURV 0
        """
        let file = try OpticsDocument.read(Data(source.utf8), extension: "zmx")
        XCTAssertEqual(file.fieldType, 2)
        XCTAssertEqual(file.glassCatalogs, ["SCHOTT", "OHARA"])
        XCTAssertEqual(file.xFields, [1, 2, 3])
        XCTAssertEqual(file.yFields, [-1, 0, 1])
        XCTAssertEqual(file.vdx, [0, 0, 0.1])
        XCTAssertEqual(file.vdy, [0, -0.1, 0.2])
        XCTAssertEqual(file.vcx, [0, 0.2, 0.3])
        XCTAssertEqual(file.vcy, [0, 0.3, 0.4])
        XCTAssertEqual(file.vignetteAngles, [0, 0, 5])
        XCTAssertTrue(file.surfaces[1].isModelGlass)
        XCTAssertEqual(file.surfaces[1].refractiveIndex, 1.523)
        XCTAssertEqual(file.surfaces[1].abbeNumber, 0)
        XCTAssertNil(file.surfaces[2].refractiveIndex)
        XCTAssertNil(file.surfaces[2].abbeNumber)
    }

    func testCodeVFieldModesAndLiteralGlassCodes() throws {
        let source = """
        RDM Y; DIM M; CSO 'OHARA' Hoya; SO 0 INF; S 12 1 500.700; S -12 2 517642; SI 0 0
        XAN 0 0; YAN 0 2; YRI 0 1.5; XRI 0 .25; YRI Z2 0 6
        """
        let file = try OpticsDocument.read(Data(source.utf8), extension: "seq")
        XCTAssertEqual(file.fieldType, 3)
        XCTAssertEqual(file.glassCatalogs, ["OHARA", "Hoya"])
        XCTAssertEqual(file.xFields, [0, 0.25])
        XCTAssertEqual(file.yFields, [0, 1.5])
        XCTAssertEqual(file.surfaces[1].refractiveIndex, 1.5)
        XCTAssertEqual(file.surfaces[1].abbeNumber, 70)
        XCTAssertEqual(file.surfaces[2].refractiveIndex, 1.517)
        XCTAssertEqual(file.surfaces[2].abbeNumber, 64.2)
    }

    func testCurvatureMode() throws {
        let header = String(repeating: "! Lens prescription\n", count: 1000)
        let seq = header + "rdm n; dim i; so 0 1e12; s 0.02 4.2 refl; sto; con; k -1; si 0 0\n"
        let file = try OpticsDocument.read(Data(seq.utf8), extension: "SEQ")
        XCTAssertEqual(file.surfaces[1].radius, 50)
        XCTAssertEqual(file.surfaces[1].conic, -1)
        XCTAssertEqual(file.surfaces[1].glass, "refl")
        XCTAssertTrue(file.surfaces[1].stop)
        XCTAssertEqual(file.unit, "in")
        XCTAssertTrue(file.surfaces[0].isObject)
        XCTAssertTrue(file.surfaces[2].isImage)
    }

    func testShortLivedPickerCopyAndSurfaceReferences() async throws {
        let data = "RDM Y;DIM M;SO 0 100;S 42 3;STO;SI 0 0;THI SO 70;CIR SS 10;RDY SI 50"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("Lens.seq.tmp")
        try data.write(to: original, atomically: true, encoding: .utf16)
        let item = ImportItem.picked(original, format: .codeV)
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
