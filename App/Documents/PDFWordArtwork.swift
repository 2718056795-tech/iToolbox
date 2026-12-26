import UIKit

/// Separate the editable PDF text from the artwork underneath it. All pixel
/// ranges are half-open and measured from the top left, like WordLine.rect.
enum PDFWordArtwork {
    static func compose(_ image: CGImage, points: CGSize, lines: [WordLine], natives: [WordGraphic] = [],
                        shapes: [WordShape] = []) throws -> WordPage {
        try Task.checkCancellation()
        let width = image.width, height = image.height
        guard points.width.isFinite, points.height.isFinite, points.width > 0, points.height > 0,
              (1...4096).contains(width), (1...4096).contains(height),
              width * height <= 8_000_000 else { throw PDFProcessor.Failure.invalid }

        func original() throws -> WordPage {
            let graphic = WordGraphic(png: try png(image), rect: CGRect(origin: .zero, size: points))
            return WordPage(points: points, lines: [], graphics: natives.isEmpty ? [graphic] : natives, shapes: shapes)
        }
        guard (1...1024).contains(lines.count) else { return try original() }
        let bitmap = try Bitmap(image, points: points)
        // Measure ink on the original page. Clearing a dark band first turns
        // white lettering into blank paper, and the page then falls back to a picture.
        var edits = [(Box, Palette)]()
        var editable = [WordLine]()
        var budget = width * height * 3
        for line in lines {
            try Task.checkCancellation()
            // A lone decimal point covers only a few pixels. Sample the em box
            // above the baseline so the amount keeps the digits' ink.
            var sample = line.rect
            if sample.height < line.fontSize * 0.45, line.fontSize > 0 {
                let extra = line.fontSize - sample.height
                sample = CGRect(x: sample.minX, y: max(0, sample.minY - extra),
                                width: sample.width, height: line.fontSize)
            }
            guard let box = bitmap.box(sample) else { return try original() }
            budget -= box.x.count * box.y.count
            guard budget >= 0 else { return try original() }
            guard let paint = bitmap.palette(in: box) else { continue }
            edits.append((box, paint))
            editable.append(WordLine(text: line.text, rect: line.rect, fontSize: line.fontSize,
                                     bold: line.bold, italic: line.italic, color: paint.ink.packedRGB))
        }
        // A hidden, stale or misaligned text layer must never be superimposed
        // on the original page. Analyze all runs before changing any pixels.
        guard WordPageAssembly.keepsEditableText(sampled: editable.count, total: lines.count) else {
            return try original()
        }
        for native in natives {
            try Task.checkCancellation()
            if let box = bitmap.box(native.rect) { bitmap.clear(box) }
        }
        for shape in shapes {
            try Task.checkCancellation()
            if let box = bitmap.box(shape.rect.insetBy(dx: -0.6, dy: -0.6)) { bitmap.clear(box) }
        }
        for (box, paint) in edits {
            try Task.checkCancellation()
            try bitmap.erase(box, paint: paint)
        }
        return WordPage(points: points, lines: editable, graphics: natives + (try bitmap.graphics()), shapes: shapes)
    }

    private static func png(_ image: CGImage) throws -> Data {
        try Task.checkCancellation()
        guard let data = autoreleasepool(invoking: { UIImage(cgImage: image).pngData() }) else {
            throw PDFProcessor.Failure.write
        }
        try Task.checkCancellation()
        return data
    }

    private struct Box {
        let x: Range<Int>
        let y: Range<Int>

        var rect: CGRect {
            CGRect(x: x.lowerBound, y: y.lowerBound, width: x.count, height: y.count)
        }
    }

    private struct Palette {
        let paper: Pixel
        let ink: Pixel
    }

    private typealias Pixel = SIMD4<UInt8>

    private struct Bitmap {
        let context: CGContext
        let pixels: UnsafeMutableBufferPointer<Pixel>
        let width: Int
        let height: Int
        let sx: CGFloat
        let sy: CGFloat

        init(_ image: CGImage, points: CGSize) throws {
            width = image.width
            height = image.height
            sx = CGFloat(width) / points.width
            sy = CGFloat(height) / points.height
            let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard sx.isFinite, sy.isFinite,
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: format),
                  let data = context.data else { throw PDFProcessor.Failure.write }
            self.context = context
            // Drawing CGImage directly into a Quartz bitmap preserves its
            // scanline order. The first RGBA row is the displayed top row.
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            pixels = UnsafeMutableBufferPointer(start: data.bindMemory(to: Pixel.self, capacity: width * height),
                                                count: width * height)
        }

        func box(_ rect: CGRect) -> Box? {
            guard !rect.isEmpty, rect.minX >= 0, rect.minY >= 0,
                  rect.maxX * sx <= CGFloat(width) + 0.01,
                  rect.maxY * sy <= CGFloat(height) + 0.01 else { return nil }
            let left = Int(floor(rect.minX * sx)), top = Int(floor(rect.minY * sy))
            let right = min(width, Int(ceil(rect.maxX * sx))), bottom = min(height, Int(ceil(rect.maxY * sy)))
            guard left < right, top < bottom else { return nil }
            return Box(x: left..<right, y: top..<bottom)
        }

        /// A flat fill and one ink produce a narrow range of antialias blends.
        /// Leave textured or multicolor runs entirely in the artwork.
        func palette(in box: Box) -> Palette? {
            var samples = [Pixel]()
            var rim = [Pixel]()
            let dx = (box.x.count + 127) / 128, dy = (box.y.count + 47) / 48
            let xs = stride(from: box.x.lowerBound, to: box.x.upperBound, by: dx)
            let ys = stride(from: box.y.lowerBound, to: box.y.upperBound, by: dy)
            for y in ys {
                for x in xs { samples.append(pixels[y * width + x]) }
                for x in [box.x.lowerBound - 1, box.x.upperBound] where (0..<width).contains(x) {
                    rim.append(pixels[y * width + x])
                }
            }
            for y in [box.y.lowerBound - 1, box.y.upperBound] where (0..<height).contains(y) {
                for x in xs { rim.append(pixels[y * width + x]) }
            }
            // A tight, bold glyph may contain more ink than background.
            // Prefer a consistent surrounding color if it also occurs inside.
            let outside = mode(rim, minimum: (rim.count * 2 + 2) / 3)
            let background = outside.flatMap { color in samples.contains(color) ? color : nil }
            guard let paper = background ?? mode(samples, minimum: 1) else { return nil }

            // Use the strong end of the contrast distribution, ignoring
            // isolated outliers and the softened edges of glyphs.
            var histogram = [Int](repeating: 0, count: 256)
            var colors = [Pixel](repeating: paper, count: 256)
            var marks = 0
            for pixel in samples {
                let delta = pixel.distance(to: paper)
                if delta <= 10 { continue }
                marks += 1
                histogram[delta] += 1
                colors[delta] = pixel
            }
            guard marks >= max(2, samples.count / 200),
                  marks * 100 <= samples.count * (background == nil ? 65 : 80) else { return nil }
            var contrast = 255, tail = marks / 20
            while contrast > 0, tail >= histogram[contrast] {
                tail -= histogram[contrast]
                contrast -= 1
            }
            guard contrast >= 24 else { return nil }
            let ink = colors[contrast]
            var mixed = 0, solid = 0
            for pixel in samples {
                let delta = pixel.distance(to: paper)
                if delta <= 10 { continue }
                if pixel.distance(to: ink) <= 18 {
                    solid += 1
                } else if !pixel.isBlend(paper, ink, fraction: delta, scale: contrast) {
                    mixed += 1
                }
            }
            guard mixed * 12 <= marks, solid * 5 >= marks else { return nil }
            return Palette(paper: paper, ink: ink)
        }

        func mode(_ values: [Pixel], minimum: Int) -> Pixel? {
            var counts = [Pixel: Int]()
            var best = minimum - 1
            var result: Pixel?
            for pixel in values {
                let count = counts[pixel, default: 0] + 1
                counts[pixel] = count
                if count > best {
                    best = count
                    result = pixel
                }
            }
            return result
        }

        /// Cover a native image with paper so later crops keep rules and
        /// banners, not a second resampled copy of the same logo.
        func clear(_ box: Box) {
            let paper = Pixel(255, 255, 255, 255)
            for y in box.y {
                for x in box.x { pixels[y * width + x] = paper }
            }
        }

        /// Grow only through ink touching an edge. Stop at a clear scanline
        /// or a continuous rule so padding can't eat the next row or column.
        func erase(_ box: Box, paint: Palette) throws {
            let pad = min(4, max(1, box.y.count / 10))
            func extent(_ range: Range<Int>, across: Range<Int>, limit: Int,
                        step: Int, crossStep: Int) -> Range<Int> {
                func continues(_ i: Int) -> Bool {
                    var marked = 0
                    for j in across {
                        if pixels[i * step + j * crossStep].distance(to: paint.paper) > 4 {
                            marked += 1
                        }
                    }
                    return marked > 0 && marked * 10 < across.count * 9
                }
                var lo = range.lowerBound, hi = range.upperBound
                while lo > max(0, range.lowerBound - pad), continues(lo), continues(lo - 1) { lo -= 1 }
                while hi < min(limit, range.upperBound + pad), continues(hi - 1), continues(hi) { hi += 1 }
                return lo..<hi
            }
            let xs = extent(box.x, across: box.y, limit: width, step: 1, crossStep: width)
            let ys = extent(box.y, across: box.x, limit: height, step: width, crossStep: 1)

            // PDF character bounds can reach into a table border. Preserve
            // uniform strokes that run right through the box on either axis.
            func rule(at start: Int, step: Int, across: Range<Int>, limit: Int) -> Bool {
                guard across.lowerBound >= 2, across.upperBound + 2 <= limit else { return false }
                let color = pixels[start + (across.lowerBound - 2) * step]
                guard color.distance(to: paint.paper) > 4,
                      pixels[start + (across.upperBound + 1) * step].distance(to: color) <= 4 else { return false }
                return across.allSatisfy { pixels[start + $0 * step].distance(to: color) <= 4 }
            }
            let columns = xs.filter { !rule(at: $0, step: width, across: ys, limit: height) }
            for y in ys {
                if y % 64 == 0 { try Task.checkCancellation() }
                if rule(at: y * width, step: 1, across: xs, limit: width) { continue }
                for x in columns { pixels[y * width + x] = paint.paper }
            }
        }

        func graphics() throws -> [WordGraphic] {
            var regions = [Box]()
            var splits = 127
            try partition(Box(x: 0..<width, y: 0..<height), depth: 0, splits: &splits, into: &regions)
            guard !regions.isEmpty else { return [] }
            guard let clean = context.makeImage() else { throw PDFProcessor.Failure.write }
            return try regions.map { region in
                guard let crop = clean.cropping(to: region.rect) else { throw PDFProcessor.Failure.write }
                let rect = CGRect(x: CGFloat(region.x.lowerBound) / sx, y: CGFloat(region.y.lowerBound) / sy,
                                  width: CGFloat(region.x.count) / sx, height: CGFloat(region.y.count) / sy)
                return WordGraphic(png: try png(crop), rect: rect)
            }
        }

        // Split on whitespace bands first, then gutters inside each band.
        // Re-project after each cut to separate staggered photos and logos.
        // At the budget limit keep the remaining artwork together, intact.
        func partition(_ box: Box, depth: Int, splits: inout Int, into result: inout [Box]) throws {
            var rows = [Bool](repeating: false, count: box.y.count)
            var columns = [Bool](repeating: false, count: box.x.count)
            for y in box.y {
                if y % 64 == 0 { try Task.checkCancellation() }
                for x in box.x {
                    let pixel = pixels[y * width + x]
                    if min(pixel.x, pixel.y, pixel.z) < 250 {
                        rows[y - box.y.lowerBound] = true
                        columns[x - box.x.lowerBound] = true
                    }
                }
            }
            // Keep stacked parts of a logo together across small internal gaps.
            let bandGap = max(2, Int(ceil(min(CGFloat(height), sy * 4.5))))
            let bands = spans(rows, offset: box.y.lowerBound, gap: bandGap)
            let gutters = spans(columns, offset: box.x.lowerBound, gap: max(3, Int(ceil(min(12, sx * 3)))))
            guard let top = bands.first?.lowerBound, let bottom = bands.last?.upperBound,
                  let left = gutters.first?.lowerBound, let right = gutters.last?.upperBound else { return }
            let xs = left..<right, ys = top..<bottom
            let parts = bands.count > 1 ? bands.map { Box(x: xs, y: $0) } : gutters.map { Box(x: $0, y: ys) }
            guard depth < 6, parts.count > 1, parts.count - 1 <= splits else {
                result.append(Box(x: xs, y: ys))
                return
            }
            splits -= parts.count - 1
            for part in parts { try partition(part, depth: depth + 1, splits: &splits, into: &result) }
        }

        func spans(_ projection: [Bool], offset: Int, gap: Int) -> [Range<Int>] {
            var result = [Range<Int>]()
            var start = -1, end = -1
            for i in projection.indices where projection[i] {
                if start >= 0 && i - end >= gap {
                    result.append((offset + start)..<(offset + end))
                    start = -1
                }
                if start < 0 { start = i }
                end = i + 1
            }
            if start >= 0 { result.append((offset + start)..<(offset + end)) }
            return result
        }
    }
}

private extension SIMD4 where Scalar == UInt8 {
    var packedRGB: UInt32 { UInt32(x) << 16 | UInt32(y) << 8 | UInt32(z) }

    func distance(to other: Self) -> Int {
        Swift.max(abs(Int(x) - Int(other.x)), abs(Int(y) - Int(other.y)), abs(Int(z) - Int(other.z)))
    }

    func isBlend(_ paper: Self, _ ink: Self, fraction: Int, scale: Int) -> Bool {
        for i in 0..<3 {
            let difference = (Int(self[i]) - Int(paper[i])) * scale
            let expected = (Int(ink[i]) - Int(paper[i])) * fraction
            if abs(difference - expected) > 24 * scale { return false }
        }
        return true
    }
}
