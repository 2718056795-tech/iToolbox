import Foundation

/// Validate the fMP4 subset of RFC 8216 §3.3 before committing each fragment.
/// Field layout reference: FFmpeg n6.1.2 libavformat/mov.c, mov_read_trex,
/// mov_read_tfhd and mov_read_trun. Only the ISO fields are read here.
/// No external media references, decoding or demuxing library are needed.
struct HLSFragment {
    private struct Defaults {
        let duration: Int
        let size: Int
    }

    private let tracks: [Int: Defaults]
    private let videoID: Int
    private let timescale: Int

    init?(_ initialization: Data) {
        // Do not accept an encrypted sample description or protection headers.
        for marker in ["pssh", "sinf", "tenc", "encv", "enca"]
            where initialization.range(of: Data(marker.utf8)) != nil { return nil }

        let input = Boxes(bytes: initialization)
        guard let headers = input.children(initialization.indices), headers.contains(where: { $0.type == "ftyp" }),
              let moov = headers.first(where: { $0.type == "moov" }),
              let movie = input.children(moov.body),
              let mvex = movie.first(where: { $0.type == "mvex" }),
              let extensions = input.children(mvex.body) else { return nil }
        var defaults = [Int: Defaults]()
        for box in extensions where box.type == "trex" {
            guard let id = input.read(box, 4), id > 0, defaults[id] == nil,
                  let duration = input.read(box, 12), let size = input.read(box, 16) else { return nil }
            defaults[id] = Defaults(duration: duration, size: size)
        }
        for track in movie where track.type == "trak" {
            guard let fields = input.children(track.body),
                  let mdia = fields.first(where: { $0.type == "mdia" }),
                  let media = input.children(mdia.body),
                  let handler = media.first(where: { $0.type == "hdlr" }),
                  input.read(handler, 8) == 0x76696465, // vide
                  let tkhd = fields.first(where: { $0.type == "tkhd" }),
                  let mdhd = media.first(where: { $0.type == "mdhd" }),
                  let id = input.afterTimestamps(tkhd), defaults[id] != nil,
                  let scale = input.afterTimestamps(mdhd), scale > 0 else { continue }
            tracks = defaults
            videoID = id
            timescale = scale
            return
        }
        return nil
    }

    /// A moof alone can claim a full timeline even if its media data never arrived.
    /// Check sample sizes against the actual mdat ranges, including multiplexed audio.
    func videoDuration(in data: Data) -> Double? {
        let input = Boxes(bytes: data)
        guard let list = input.children(data.indices) else { return nil }
        var videoTicks = 0.0
        var sampleBudget = 1_000_000
        var next = 0
        while next < list.count {
            let moof = list[next]
            next += 1
            if moof.type != "moof" {
                guard moof.type != "mdat" else { return nil }
                continue
            }
            var payloads = [Range<Int>]()
            while next < list.count, list[next].type != "moof" {
                let box = list[next]
                if box.type == "mdat" {
                    guard !box.body.isEmpty else { return nil }
                    payloads.append(box.body)
                }
                next += 1
            }
            guard !payloads.isEmpty, let boxes = input.children(moof.body) else { return nil }
            var previous: Int?
            var spans = [(bytes: Range<Int>, video: Bool)]()
            for traf in boxes where traf.type == "traf" {
                guard let table = input.children(traf.body),
                      let header = table.first(where: { $0.type == "tfhd" }),
                      let flags = input.read(header, 0), flags & 1 == 0,
                      let id = input.read(header, 4), let track = tracks[id] else { return nil }
                let base = flags & 0x020000 != 0 ? moof.start : previous ?? moof.start
                var cursor = flags & 2 == 0 ? 8 : 12
                var duration = track.duration
                var size = track.size
                if flags & 8 != 0 {
                    guard let value = input.read(header, cursor) else { return nil }
                    duration = value
                    cursor += 4
                }
                if flags & 0x10 != 0 {
                    guard let value = input.read(header, cursor) else { return nil }
                    size = value
                }
                var offset = base
                for run in table where run.type == "trun" {
                    guard let options = input.read(run, 0), let count = input.read(run, 4),
                          count <= sampleBudget else { return nil }
                    sampleBudget -= count
                    var sample = 8
                    if options & 1 != 0 {
                        guard let delta = input.read(run, sample) else { return nil }
                        offset = base + Int(Int32(truncatingIfNeeded: delta))
                        sample += 4
                    }
                    if options & 4 != 0 { sample += 4 }
                    let stride = (options & 0x0f00).nonzeroBitCount * 4
                    guard sample + count * stride <= run.body.count else { return nil }
                    let start = offset
                    for index in 0..<count {
                        if index % 1024 == 0 && Task.isCancelled { return nil }
                        var ticks = duration
                        var length = size
                        let field = sample + index * stride
                        if options & 0x100 != 0 {
                            guard let value = input.read(run, field) else { return nil }
                            ticks = value
                        }
                        if options & 0x200 != 0 {
                            guard let value = input.read(run, field + (options & 0x100 != 0 ? 4 : 0)) else { return nil }
                            length = value
                        }
                        guard length <= data.endIndex - offset else { return nil }
                        if id == videoID {
                            guard length > 0, ticks > 0 else { return nil }
                            videoTicks += Double(ticks)
                        }
                        offset += length
                    }
                    guard start < offset else { continue }
                    guard payloads.contains(where: { $0.lowerBound <= start && offset <= $0.upperBound }) else { return nil }
                    spans.append((start..<offset, id == videoID))
                }
                previous = offset
            }
            guard !spans.isEmpty else { return nil }
            spans.sort { $0.bytes.lowerBound < $1.bytes.lowerBound }
            for i in spans.indices.dropFirst() where spans[i - 1].bytes.upperBound > spans[i].bytes.lowerBound {
                return nil
            }
            for span in spans where span.video && !data[span.bytes].contains(where: { $0 != 0 }) { return nil }
        }
        return videoTicks > 0 ? videoTicks / Double(timescale) : nil
    }

    private struct Box {
        let type: String
        let start: Int
        let body: Range<Int>
    }

    /// Only follow the explicit container hierarchy, bounding each read to its own box.
    private struct Boxes {
        let bytes: Data

        func children(_ range: Range<Int>) -> [Box]? {
            var children = [Box]()
            var position = range.lowerBound
            while position < range.upperBound {
                guard children.count < 8192, !Task.isCancelled else { return nil }
                let head = Array(bytes[position..<min(position + 16, range.upperBound)])
                guard let size = MediaFormat.atomSize(head, remaining: range.upperBound - position,
                                                      allowsToEnd: false) else { return nil }
                let type = String(decoding: head[4..<8], as: UTF8.self)
                guard type != "pssh" else { return nil }
                children.append(Box(type: type, start: position, body: (position + size.header)..<(position + size.length)))
                position += size.length
            }
            return children
        }

        func read(_ box: Box, _ offset: Int) -> Int? {
            let start = box.body.lowerBound + offset
            guard start + 4 <= box.body.upperBound else { return nil }
            return bytes[start..<(start + 4)].reduce(0) { ($0 << 8) | Int($1) }
        }

        func afterTimestamps(_ box: Box) -> Int? {
            guard let header = read(box, 0), header >> 24 <= 1 else { return nil }
            return read(box, header >> 24 == 0 ? 12 : 20)
        }
    }
}
