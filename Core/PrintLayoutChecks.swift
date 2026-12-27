import Foundation

extension PrintLayout {
    /// PDFKit may interleave columns, join lines, or expand a ligature on a
    /// composed sheet. Check multiplicities, so a second copy of the same
    /// paragraph cannot disappear just because the first one is selectable.
    struct TextCheck: Equatable {
        private var counts: [Unicode.Scalar: Int] = [:]

        mutating func include(_ text: String) {
            for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars
            where !scalar.properties.isWhitespace && scalar.value != 0xad {
                counts[scalar, default: 0] += 1
            }
        }

        func matches(_ text: String) -> Bool {
            var other = TextCheck()
            other.include(text)
            return counts == other.counts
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
