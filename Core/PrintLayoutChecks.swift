import Foundation

extension PrintLayout {
    /// PDFKit may interleave independent columns or expand ligatures.
    /// Preserve digit order inside each number without imposing reading order
    /// across cells. Keep duplicates and the original decimal separators.
    struct TextCheck: Equatable {
        private var counts: [Unicode.Scalar: Int] = [:]
        private var numbers: [String: Int] = [:]

        mutating func include(_ text: String) {
            var number = ""
            var separator: Unicode.Scalar?
            for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars {
                if scalar.value == 0xad { continue }
                if !scalar.properties.isWhitespace { counts[scalar, default: 0] += 1 }
                if scalar.properties.generalCategory == .decimalNumber {
                    if let separator { number.unicodeScalars.append(separator) }
                    separator = nil
                    number.unicodeScalars.append(scalar)
                } else if !number.isEmpty, separator == nil, ".,٫٬".unicodeScalars.contains(scalar) {
                    separator = scalar
                } else {
                    if !number.isEmpty { numbers[number, default: 0] += 1 }
                    number = ""
                    separator = "+-−".unicodeScalars.contains(scalar) ? scalar : nil
                }
            }
            if !number.isEmpty { numbers[number, default: 0] += 1 }
        }

        func matches(_ text: String) -> Bool {
            var other = TextCheck()
            other.include(text)
            return self == other
        }

        private mutating func add(_ part: TextCheck) {
            for (scalar, count) in part.counts { counts[scalar, default: 0] += count }
            for (number, count) in part.numbers { numbers[number, default: 0] += count }
        }

        private static func compact(_ text: String) -> String {
            text.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace && $0 != "\u{ad}" }
        }

        /// Trust rectangular selections only when they account for the whole
        /// sheet. Some PDFKit versions return partial or overlapping selections.
        static func matches(_ text: String, regions: [(expected: String, selected: String?)]) -> Bool {
            var source = TextCheck(), whole = TextCheck(), selections = TextCheck()
            whole.include(text)
            var sameNumbers = true
            for region in regions {
                var before = TextCheck()
                before.include(region.expected)
                source.add(before)
                guard let selected = region.selected else { continue }
                var after = TextCheck()
                after.include(selected)
                selections.add(after)
                // Quarter-turned labels can gain spaces between individual
                // glyphs. Accept that only if the characters still line up.
                if before.numbers != after.numbers && compact(region.expected) != compact(selected) {
                    sameNumbers = false
                }
            }
            guard source.counts == whole.counts else { return false }
            if regions.allSatisfy({ $0.selected != nil }), selections.counts == whole.counts {
                return sameNumbers
            }
            return source.numbers == whole.numbers || compact(regions.map(\.expected).joined()) == compact(text)
        }
    }

    /// Average RGB ink in small tiles. Comparing a reopened sheet against
    /// this bounded reference catches lost scans, swapped cells and blank
    /// outputs even when there is no selectable text to check.
    struct PixelCheck {
        static let edge = 384
        private static let tile = 8
        private static let width = edge / tile
        private let ink: [UInt8]

        init(rgbx: UnsafeRawBufferPointer) throws {
            guard rgbx.count == Self.edge * Self.edge * 4 else { throw Issue.invalidPage }
            var samples = [UInt8]()
            samples.reserveCapacity(Self.width * Self.width * 3)
            let n = Self.tile
            for y in stride(from: 0, to: Self.edge, by: n) {
                try Task.checkCancellation()
                for x in stride(from: 0, to: Self.edge, by: n) {
                    var red = 0, green = 0, blue = 0
                    for row in y..<(y + n) {
                        var offset = (row * Self.edge + x) * 4
                        for _ in 0..<n {
                            red += 255 - Int(rgbx[offset])
                            green += 255 - Int(rgbx[offset + 1])
                            blue += 255 - Int(rgbx[offset + 2])
                            offset += 4
                        }
                    }
                    samples.append(UInt8(red / (n * n)))
                    samples.append(UInt8(green / (n * n)))
                    samples.append(UInt8(blue / (n * n)))
                }
            }
            ink = samples
        }

        func matches(_ other: PixelCheck) -> Bool {
            // Allow font hinting, interpolation and PDF colour conversion.
            // Also compare local blocks so a dark photo cannot hide a missing
            // neighbouring page on a multi-up sheet.
            var total = 0, difference = 0
            let block = Self.width / 4
            for y in stride(from: 0, to: Self.width, by: block) {
                for x in stride(from: 0, to: Self.width, by: block) {
                    var weight = 0, delta = 0
                    for row in y..<(y + block) {
                        let start = (row * Self.width + x) * 3
                        for i in start..<(start + block * 3) {
                            let a = Int(ink[i]), b = Int(other.ink[i])
                            weight += max(a, b)
                            delta += abs(a - b)
                        }
                    }
                    if delta > 3 * block * block * 3 && delta * 2 > weight { return false }
                    total += weight
                    difference += delta
                }
            }
            return difference <= 48 || difference * 2 <= total
        }
    }

    /// Apply the threshold to a tightly packed, single-channel 8-bit image.
    /// Work in strips so even the largest page can be cancelled mid-conversion.
    static func binarize(_ bytes: UnsafeMutableRawBufferPointer, threshold: Int, progress: Progress) throws {
        guard (1...254).contains(threshold) else { throw Issue.invalidSettings }
        let cutoff = UInt8(threshold)
        let strip = 65_536
        for offset in stride(from: 0, to: bytes.count, by: strip) {
            try Task.checkCancellation()
            if progress.isCancelled { throw CancellationError() }
            for i in offset..<min(offset + strip, bytes.count) {
                bytes[i] = bytes[i] < cutoff ? 0 : 255
            }
        }
    }
}
