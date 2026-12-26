import Foundation

/// Fractions of the visible crop box, in screen order. PDF coordinates start
/// at the bottom left and /Rotate is clockwise in the viewer.
struct DocumentCrop: Codable, Equatable {
    var top: Double
    var right: Double
    var bottom: Double
    var left: Double

    init(all: Double) {
        top = all
        right = all
        bottom = all
        left = all
    }

    func bounds(in box: CGRect, rotation: Int) -> CGRect? {
        let margins = [top, right, bottom, left]
        guard rotation.isMultiple(of: 90), !box.isEmpty, !box.isInfinite,
              margins.allSatisfy({ (0...0.400001).contains($0) }) else { return nil }
        let turns = ((rotation / 90) % 4 + 4) % 4
        let t = margins[turns], r = margins[(turns + 1) % 4]
        let b = margins[(turns + 2) % 4], l = margins[(turns + 3) % 4]
        return CGRect(x: box.minX + box.width * l, y: box.minY + box.height * b,
                      width: box.width * (1 - l - r), height: box.height * (1 - t - b))
    }
}

enum DocumentSizeChange: Equatable {
    case unchanged, reduced(String), increased(String)

    init(before: Int, after: Int) {
        guard before > 0, after > 0, before != after else {
            self = .unchanged
            return
        }
        let percent = Double(abs(before - after)) / Double(before) * 100
        let text: String
        if percent < 0.1 {
            text = "<0.1%"
        } else {
            let rounded = (percent * 10).rounded(.down) / 10
            let value = after < before ? min(99.9, rounded) : rounded
            text = value.formatted(.number.precision(.fractionLength(0...1))) + "%"
        }
        self = after < before ? .reduced(text) : .increased(text)
    }
}
