#if DEBUG && targetEnvironment(simulator)
import UIKit

@MainActor
enum PDFSample {
    // Keep the temporary source alive while PDFSession copies it asynchronously.
    private static var source: MediaFolder?

    static func startIfRequested(_ session: PDFSession) {
        guard ProcessInfo.processInfo.arguments.contains("-itb-pdf-fixture"),
              source == nil, session.book.pages.isEmpty, !session.busy else { return }
        do {
            let folder = try MediaFolder()
            let url = folder.url.appendingPathComponent("山海手记.pdf")
            let bounds = CGRect(x: 0, y: 0, width: 420, height: 560)
            let renderer = UIGraphicsPDFRenderer(bounds: bounds)
            try renderer.writePDF(to: url) { context in
                draw(context, title: "云岭", caption: "01    MISTY HILLS",
                     sky: 0xD3EFE5, far: 0x83C6B9, near: 0x308F87, ink: 0x104E50, sunX: 290)
                draw(context, title: "晚霞", caption: "02    SUNSET BAY",
                     sky: 0xFFE2C4, far: 0xF29E71, near: 0xCF604E, ink: 0x783443, sunX: 120)
                draw(context, title: "月色", caption: "03    MOON ISLE",
                     sky: 0xD8DFFB, far: 0x9DABEC, near: 0x657CCA, ink: 0x293775, sunX: 230)
            }
            source = folder
            session.add([.picked(url, format: .pdf)])
        } catch {
            session.failure = error.localizedDescription
        }
    }

    private static func draw(_ page: UIGraphicsPDFRendererContext, title: String, caption: String,
                             sky: Int, far: Int, near: Int, ink: Int, sunX: CGFloat) {
        func color(_ rgb: Int) -> UIColor {
            UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        page.beginPage()
        let context = page.cgContext
        context.setFillColor(color(sky).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 420, height: 560))
        (caption as NSString).draw(at: CGPoint(x: 34, y: 36), withAttributes: [
            .font: UIFont.monospacedSystemFont(ofSize: 18, weight: .medium), .foregroundColor: color(ink)
        ])
        (title as NSString).draw(at: CGPoint(x: 30, y: 68), withAttributes: [
            .font: UIFont.systemFont(ofSize: 70, weight: .semibold), .foregroundColor: color(ink)
        ])
        context.setFillColor(color(0xFFF9DC).cgColor)
        context.fillEllipse(in: CGRect(x: sunX - 75, y: 185, width: 150, height: 150))
        for (i, rgb) in [far, near, ink].enumerated() {
            let y = 290 + CGFloat(i) * 76
            let delta: CGFloat = i == 1 ? -125 : 115
            context.setFillColor(color(rgb).cgColor)
            context.move(to: CGPoint(x: 0, y: y))
            context.addCurve(to: CGPoint(x: 420, y: y - 12), control1: CGPoint(x: sunX * 0.5, y: y + delta),
                             control2: CGPoint(x: sunX + 88, y: y - delta))
            context.addLine(to: CGPoint(x: 420, y: 560))
            context.addLine(to: CGPoint(x: 0, y: 560))
            context.closePath()
            context.fillPath()
        }
    }
}
#endif
