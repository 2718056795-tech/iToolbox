#if DEBUG && targetEnvironment(simulator)
import UIKit

/// A generated PDF, read through exactly the same rasterizer and Vision path as user documents.
@MainActor
enum TableSample {
    static func make(in folder: URL) throws -> URL {
        let file = folder.appendingPathComponent("ITBTable.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 200)
        let rows = [["Item", "Count", "Price"], ["Coffee", "12", "36.50"], ["Tea", "25", "44.00"], ["Milk", "18", "20.50"]]
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: file) { page in
            page.beginPage()
            let context = page.cgContext
            context.setStrokeColor(UIColor.darkGray.cgColor)
            context.setLineWidth(0.5)
            for (r, values) in rows.enumerated() {
                for (c, text) in values.enumerated() {
                    let rect = CGRect(x: 18 + 88 * c, y: 20 + 40 * r, width: 88, height: 40)
                    context.stroke(rect)
                    (text as NSString).draw(at: CGPoint(x: rect.minX + 8, y: rect.minY + 11),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.black])
                }
            }
        }
        return file
    }
}
#endif
