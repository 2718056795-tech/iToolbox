import Foundation

/// Layout for an offline watermark. Drawing stays in the app; this keeps the
/// placement rules testable without PDFKit.
enum PDFWatermark {
    enum Placement: String, Codable, CaseIterable, Sendable {
        case tile, header, footer
    }

    /// `0` keeps the size derived from density, which is the existing tiled mark.
    static func fontSize(page: CGSize, density: Int, requested: Double) -> CGFloat {
        if requested.isFinite, requested > 0 { return CGFloat(min(72, max(8, requested))) }
        let steps = max(1, density)
        let cell = min(page.width, page.height) / CGFloat(steps)
        guard cell.isFinite, cell > 0 else { return 12 }
        return cell * 0.12
    }

    static func band(page: CGSize, placement: Placement, fontSize: CGFloat) -> CGRect {
        let height = max(fontSize * 1.8, 20)
        let inset: CGFloat = 18
        switch placement {
        case .tile:
            return CGRect(origin: .zero, size: page)
        case .header:
            return CGRect(x: inset, y: 14, width: max(1, page.width - inset * 2), height: height)
        case .footer:
            return CGRect(x: inset, y: max(14, page.height - height - 14),
                          width: max(1, page.width - inset * 2), height: height)
        }
    }
}
