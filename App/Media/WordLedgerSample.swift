#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Identical synthetic input for the real PDFKit converter, the in-app
/// Word preview, the saved copy and the independent print reader.
enum LedgerFixture {
    static func make() -> Data {
        var drawing = "q 80 0 0 40 40 760 cm /Symbol Do Q\n"
        func label(_ word: String, at x: Int, _ y: Int, size: Int = 16) {
            drawing += "BT /F \(size) Tf \(x) \(y) Td (\(word)) Tj ET\n"
        }
        label("SAMPLE", at: 140, 773, size: 20)
        for (row, pair) in [("ID", "AMOUNT"), ("000123", "-17.25"), ("000124", "135.60")].enumerated() {
            label(pair.0, at: 50, 682 - 32 * row)
            label(pair.1, at: 395, 682 - 32 * row)
        }
        label("ARCHIVE", at: 48, 17, size: 11)
        return page(drawing, size: "595 842")
    }

    static func page(_ drawing: String, size: String, cidObjects: [String] = []) -> Data {
        func stream(_ content: String, _ options: String = "") -> String {
            "<< \(options) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let image = "/Type /XObject /Subtype /Image /Width 2 /Height 1 /BitsPerComponent 8 /Filter /ASCIIHexDecode"
        let extraFont = cidObjects.isEmpty ? "" : " /CID 8 0 R"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(size)] /Resources << /Font << /F 4 0 R\(extraFont) >> /XObject << /Symbol 6 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            stream(drawing),
            stream("DC10300650CC>", image + " /ColorSpace /DeviceRGB /SMask 7 0 R"),
            stream("80FF>", image + " /ColorSpace /DeviceGray")
        ] + cidObjects
        var value = "%PDF-1.5\n"
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", value.utf8.count)
            value += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = value.utf8.count
        value += table + "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(value.utf8)
    }
}
#endif
