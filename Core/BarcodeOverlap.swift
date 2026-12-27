import Foundation

/// Vision can report one Code 128 symbol as many overlapping observations.
/// Keep labels whose boxes do not cover the same mark.
enum BarcodeOverlap {
    static func sameMark(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = a.intersection(b)
        guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return false }
        let smaller = min(a.width * a.height, b.width * b.height)
        guard smaller > 0 else { return false }
        return overlap.width * overlap.height / smaller > 0.45
    }
}
