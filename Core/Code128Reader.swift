/// Conservative Code 128 fallback for upright or quarter-turned grayscale rasters.
/// Rows are stored top to bottom. Only independently confirmed scanlines count.
enum Code128Reader {
    struct Label {
        let x: Int
        let y: Int
        let bytes: [UInt8]
    }

    // ISO/IEC 15417 Code 128 symbol values 0...105, as alternating bar/space
    // widths in modules. These are numeric encoding constants, not decoder code.
    // The seven-element stop pattern (2331112) is checked separately.
    private static let symbols: [Int: Int] = {
        let widths = [
            212222, 222122, 222221, 121223, 121322, 131222, 122213, 122312, 132212, 221213,
            221312, 231212, 112232, 122132, 122231, 113222, 123122, 123221, 223211, 221132,
            221231, 213212, 223112, 312131, 311222, 321122, 321221, 312212, 322112, 322211,
            212123, 212321, 232121, 111323, 131123, 131321, 112313, 132113, 132311, 211313,
            231113, 231311, 112133, 112331, 132131, 113123, 113321, 133121, 313121, 211331,
            231131, 213113, 213311, 213131, 311123, 311321, 331121, 312113, 312311, 332111,
            314111, 221411, 431111, 111224, 111422, 121124, 121421, 141122, 141221, 112214,
            112412, 122114, 122411, 142112, 142211, 241211, 221114, 413111, 241112, 134111,
            111242, 121142, 121241, 114212, 124112, 124211, 411212, 421112, 421211, 212141,
            214121, 412121, 111143, 111341, 131141, 114113, 114311, 411113, 411311, 113141,
            114131, 311141, 411131, 211412, 211214, 211232,
        ]
        return Dictionary(uniqueKeysWithValues: widths.enumerated().map { ($0.element, $0.offset) })
    }()

    private enum Set { case a, b, c }

    private static func payload(_ words: [Int]) -> [UInt8]? {
        guard words.count >= 3, let start = words.first, let check = words.last else { return nil }
        var set: Set = start == 103 ? .a : start == 104 ? .b : .c
        var shift = false
        var sum = start
        var bytes = [UInt8]()
        for i in 1..<(words.count - 1) {
            let value = words[i]
            sum = (sum + i * value) % 103
            if set == .c && value <= 99 {
                bytes.append(UInt8(48 + value / 10))
                bytes.append(UInt8(48 + value % 10))
            } else if value <= 95 {
                let useA = (set == .a) != shift
                bytes.append(UInt8(useA && value >= 64 ? value - 64 : value + 32))
                shift = false
            } else if shift {
                return nil
            } else {
                switch value {
                case 98: shift = true
                case 99: set = .c
                case 100 where set != .b: set = .b
                case 101 where set != .a: set = .a
                default: return nil // Never silently strip FNC or interpret GS1 as plain text.
                }
            }
        }
        guard !shift, !bytes.isEmpty, sum == check else { return nil }
        return bytes
    }

    private struct Line {
        // Even runs are white, including zero-width margins at clipped edges.
        var runs = [0]

        init(_ pixels: [UInt8]) {
            guard let low = pixels.min(), let high = pixels.max(), high - low >= 48 else { return }
            let threshold = (Int(low) + Int(high)) / 2
            for pixel in pixels {
                if (Int(pixel) < threshold) != runs.count.isMultiple(of: 2) { runs.append(0) }
                runs[runs.count - 1] += 1
            }
            if runs.count.isMultiple(of: 2) { runs.append(0) }
        }

        func pattern(at index: Int, stop: Bool = false) -> (Int, Double)? {
            let end = index + (stop ? 7 : 6)
            guard end <= runs.count else { return nil }
            let module = Double(runs[index..<end].reduce(0, +)) / (stop ? 13 : 11)
            guard module >= 1.5 else { return nil }
            var key = 0
            for width in runs[index..<end] {
                let ratio = Double(width) / module
                let rounded = ratio.rounded()
                guard (1...4).contains(rounded), abs(ratio - rounded) <= 0.42 else { return nil }
                key = key * 10 + Int(rounded)
            }
            return (key, module)
        }

        func read(at index: Int) -> (end: Int, bytes: [UInt8])? {
            // Require ten modules of quiet zone on both sides.
            guard runs[index - 1] >= 15, let (key, unit) = pattern(at: index),
                  Double(runs[index - 1]) >= 10 * unit,
                  let start = symbols[key], start >= 103 else { return nil }
            var words = [start]
            var i = index + 6
            while i + 7 < runs.count {
                if let (stop, scale) = pattern(at: i, stop: true), stop == 2331112,
                   abs(scale / unit - 1) < 0.20, Double(runs[i + 7]) >= 10 * scale,
                   let bytes = payload(words) {
                    return (i + 7, bytes)
                }
                guard let (pattern, scale) = pattern(at: i), abs(scale / unit - 1) < 0.20,
                      let word = symbols[pattern], word < 103 else { return nil }
                words.append(word)
                i += 6
            }
            return nil
        }
    }

    private struct Track {
        let label: Label
        var row: Int
        var left: Int
        var hits = 1
    }

    static let maxEdge = 3200

    static func scan(_ pixels: [UInt8], width: Int, height: Int,
                     check: () throws -> Void = { try Task.checkCancellation() }) throws -> [Label] {
        try check()
        guard (1...maxEdge).contains(width), (1...maxEdge).contains(height),
              pixels.count == width * height else { throw BarcodeReport.Limit.exceeded }
        var result = [Label]()
        for vertical in [false, true] {
            let length = vertical ? height : width
            let rows = vertical ? width : height
            let step = max(1, rows / 160)
            var active = [Track]()
            for row in stride(from: 0, to: rows, by: step) {
                try check()
                let samples = (0..<length).map { pixels[vertical ? $0 * width + row : row * width + $0] }
                var line = Line(samples)
                if line.runs.count == 1 {
                    active.removeAll(keepingCapacity: true)
                    continue
                }
                // Allow small alignment changes on skewed labels, keeping only nearby tracks.
                active.removeAll { row - $0.row > 4 * step }
                for reverse in [false, true] {
                    if reverse { line.runs.reverse() }
                    var i = 1
                    var offset = line.runs[0]
                    while i + 25 < line.runs.count {
                        guard let (end, bytes) = line.read(at: i) else {
                            offset += line.runs[i] + line.runs[i + 1]
                            i += 2
                            continue
                        }
                        let right = offset + line.runs[i..<end].reduce(0, +)
                        let left = reverse ? length - right : offset
                        if let k = active.lastIndex(where: {
                            $0.row < row && abs($0.left - left) <= row - $0.row + 1 && $0.label.bytes == bytes
                        }) {
                            active[k].row = row
                            active[k].left = left
                            active[k].hits += 1
                            if active[k].hits == 3 {
                                guard result.count < BarcodeReport.maxCodes else { throw BarcodeReport.Limit.exceeded }
                                result.append(active[k].label)
                            }
                        } else {
                            let label = Label(x: vertical ? row : left, y: vertical ? left : row, bytes: bytes)
                            active.append(Track(label: label, row: row, left: left))
                        }
                        offset = right + line.runs[end]
                        i = end + 1
                    }
                }
            }
        }
        return result.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    }
}
