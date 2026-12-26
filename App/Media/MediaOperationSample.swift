#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import AVFoundation
import Compression
import ImageIO
import UniformTypeIdentifiers

/// Visible only during an explicit simulator test. No PhotoKit, picker or network access.
struct MediaOperationSample: View {
    /// A two-second QuickTime MOV with H.264 video and a stereo PCM tone.
    nonisolated static func sampleVideo() throws -> Data {
        try MediaChecks.unpack(MediaChecks.movie)
    }

    /// Four seconds of synthetic video. The calling UI test owns the temporary folder.
    nonisolated static func gifVideo(in folder: URL) async throws -> URL {
        try Task.checkCancellation()
        let output = folder.appendingPathComponent("环形轨迹.mov")
        try MediaChecks.unpack(MediaChecks.orbit).write(to: output, options: .withoutOverwriting)
        return output
    }

    @State private var started = false
    @State private var report: String?

    var body: some View {
        Section("模拟器验证") {
            Button("运行媒体验证") {
                started = true
                Task {
                    do { report = try await MediaChecks.run() }
                    catch { report = "验证失败\n\(error.localizedDescription)" }
                }
            }
            .disabled(started)
            .accessibilityIdentifier("media-verify")
            if let report {
                Text(report).font(.footnote.monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("media-report")
            } else if started {
                Text("正在转换本地样本并解码结果…")
            }
        }
    }
}

private struct MediaChecks {
    let root: URL

    static func run() async throws -> String {
        let temporary = try MediaFolder()
        defer { withExtendedLifetime(temporary) {} }
        let checks = MediaChecks(root: temporary.url)
        let images = try await checks.verifyImages()
        let movies = try await checks.verifyMovies()
        try await verifyMediaReplacementRetention()
        return images + "\n" + movies + "\n失败或取消后保留已选原件与结果"
    }

    private func check(_ passed: Bool, _ reason: String) throws {
        guard passed else { throw MediaFailure(reason) }
    }

    // Reuse production file import and processing. For live photos start at the point
    // where Photos has delivered the paired MOV, without querying the photo library.
    private func convert(_ job: MediaJob, _ sources: [URL], limit: Int64? = nil) async throws -> [MediaFile] {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let copies: [URL]
        if job.isLive {
            copies = sources
        } else {
            let items = sources.map { ImportItem.picked($0, format: job.fileFormat) }
            copies = try await MediaSources.documents(items, in: folder)
        }
        let paths = try await MediaProcessor.run(job, copies.map(MediaFile.init), limit, "样本", folder)
        return try paths.map(MediaFile.init)
    }

    private func one(_ job: MediaJob, _ source: URL, limit: Int64? = nil) async throws -> MediaFile {
        let results = try await convert(job, [source], limit: limit)
        guard results.count == 1, let file = results.first else { throw MediaFailure("\(job.rawValue)输出数量不对") }
        return file
    }

    private func reject(_ job: MediaJob, _ url: URL, limit: Int64? = nil, reason: String) async throws {
        do { _ = try await one(job, url, limit: limit) }
        catch let failure as MediaFailure where failure.localizedDescription.contains(reason) { return }
        throw MediaFailure("\(job.rawValue)未拒绝错误输入")
    }

    private func verifyImages() async throws -> String {
        let red = try fixture(Self.heic, "red.heic")
        let blue = try bluePNG()
        let original = try Data(contentsOf: blue)
        let jpg = try await one(.jpg, red)
        let png = try await one(.png, red)
        for (file, type) in [(jpg, UTType.jpeg), (png, UTType.png)] {
            let frame = try image(file.url, type)
            try check(frame.width == 128 && frame.height == 96, "HEIC 转换尺寸错误")
            try check(pixel(frame).red, "HEIC 转换色彩错误")
        }
        let transparent = try await one(.png, blue)
        let flattened = try await one(.jpg, blue)
        let alpha = try pixel(image(transparent.url, .png), corner: true).alpha
        let matte = try pixel(image(flattened.url, .jpeg), corner: true)
        try check(alpha == 0 && matte.white, "透明 PNG 或 JPG 白底错误")

        let order = [blue, red]
        let renamed = try await convert(.rename, order)
        try check(renamed.map { $0.url.lastPathComponent } == ["样本_001.png", "样本_002.heic"], "重命名顺序或扩展名错误")
        for (file, source) in zip(renamed, order) {
            try check(Data(contentsOf: file.url) == Data(contentsOf: source), "重命名改变了内容")
        }

        let pdf = try await convert(.toPDF, order)
        guard pdf.count == 1, let document = CGPDFDocument(pdf[0].url as CFURL),
              document.numberOfPages == order.count else { throw MediaFailure("多图 PDF 页数错误") }
        let pages = try await convert(.fromPDF, [pdf[0].url])
        try check(pages.count == order.count, "PDF 转图片数量错误")
        for (index, page) in pages.enumerated() {
            let frame = try image(page.url, .png)
            let sample = try pixel(frame)
            try check(frame.height == 2400 && frame.width == 1696, "PDF PNG 分辨率错误")
            try check(index == 0 ? sample.blue : sample.red, "PDF 图片顺序错误")
        }
        let tall = root.appendingPathComponent("tall.pdf")
        let rect = CGRect(x: 0, y: 0, width: 200, height: 1101)
        try UIGraphicsPDFRenderer(bounds: rect).writePDF(to: tall) { renderer in
            renderer.beginPage()
            renderer.cgContext.fill(rect)
        }
        let tallPage = try await one(.fromPDF, tall)
        let edge = try image(tallPage.url, .png).height
        try check(edge == 2400, "PDF 转 PNG 超出 2400 像素")

        let budget: Int64 = 5_000
        try check(Int64(original.count) > budget, "图片样本没有触发压缩")
        let compressed = try await one(.imageSize, blue, limit: budget)
        let frame = try image(compressed.url, .jpeg)
        try check(compressed.bytes <= budget && frame.width <= 256 && frame.height <= 192, "压缩图片大小或尺寸错误")
        let clone = try await one(.imageSize, blue, limit: Int64(original.count))
        try check(Data(contentsOf: clone.url) == original && Data(contentsOf: blue) == original, "压缩改变原件或等额副本")
        try await reject(.imageSize, blue, limit: 1, reason: "上限")
        let broken = root.appendingPathComponent("broken.png")
        try Data("invalid".utf8).write(to: broken)
        try await reject(.imageSize, broken, limit: budget, reason: "图片损坏")
        return """
        HEIC → JPG、PNG，透明度与白底已核对
        重命名 \(renamed.count) 份，内容逐字节一致
        PDF → PNG \(pages.count) 页，顺序一致，长边 \(edge)
        图片 \(original.count) → \(compressed.bytes) / \(budget) 字节
        """
    }

    private func verifyMovies() async throws -> String {
        let sample = root.appendingPathComponent("reused-output.tmp")
        try Data(repeating: 0, count: 2048).write(to: sample)
        _ = try sample.resourceValues(forKeys: [.fileSizeKey])
        let first = try MediaFile(sample)
        try Data(repeating: 0, count: 256).write(to: sample, options: .atomic)
        let second = try MediaFile(sample)
        try check(first.bytes == 2048 && second.bytes == 256, "使用了上一次导出的文件大小")
        try FileManager.default.removeItem(at: sample)

        let clip = try fixture(Self.movie, "tone.mov")
        let original = try Data(contentsOf: clip)
        let silent = try fixture(Self.silent, "silent.mov")
        let audioTail = try fixture(Self.longerAudio, "tail.mov")
        let paired = try await one(.liveMovie, clip)
        try check(paired.url.pathExtension == "mov" && Data(contentsOf: paired.url) == original, "实况 MOV 内容变化")
        let dimensions = try await verifyMovie(paired.url)
        let animation = try await one(.liveGIF, audioTail)
        let count = try verifyGIF(animation.url)
        let gifReport = try await verifyVideoGIF(clip: clip, audioTail: audioTail, portrait: silent)
        let audio = try await one(.audio, clip)
        let samples = try verifyTone(audio.url)
        try await reject(.audio, silent, reason: "没有音轨")

        let budget: Int64 = 250_000
        try check(Int64(original.count) > budget, "视频样本没有触发压缩")
        let compressed = try await one(.movieSize, clip, limit: budget)
        try check(compressed.url.pathExtension == "mp4" && compressed.bytes <= budget, "视频格式或大小不符合要求")
        _ = try await verifyMovie(compressed.url)
        let clone = try await one(.movieSize, clip, limit: Int64(original.count))
        try check(Data(contentsOf: clone.url) == original && Data(contentsOf: clip) == original, "视频原件或等额副本变化")
        return """
        MOV \(dimensions)，GIF \(count) 帧，已排除多余音频尾段
        \(gifReport)
        M4A 解码 \(samples) 帧，包含有效声音
        MP4 \(original.count) → \(compressed.bytes) / \(budget) 字节
        已拒绝损坏图片、过小限额和无音轨视频
        """
    }

    // A blue noise field with a transparent border exercises alpha, JPEG and the size budget.
    private func bluePNG() throws -> URL {
        let url = root.appendingPathComponent("blue.png")
        guard let canvas = bitmap(width: 256, height: 192), let raw = canvas.data else { throw MediaFailure("无法生成蓝色样本") }
        let bytes = raw.assumingMemoryBound(to: UInt8.self)
        canvas.clear(CGRect(x: 0, y: 0, width: 256, height: 192))
        var seed: UInt32 = 17
        for y in 16..<176 {
            for x in 16..<240 {
                let i = y * canvas.bytesPerRow + 4 * x
                seed = seed &* 1_664_525 &+ 1_013_904_223
                bytes[i] = UInt8(seed >> 26)
                bytes[i + 1] = UInt8((seed >> 18) & 63)
                bytes[i + 2] = 240
                bytes[i + 3] = 255
            }
        }
        guard let cg = canvas.makeImage(), let data = UIImage(cgImage: cg).pngData() else {
            throw MediaFailure("无法生成透明样本")
        }
        try data.write(to: url)
        return url
    }

    private func image(_ url: URL, _ type: UTType) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let actual = CGImageSourceGetType(source),
              actual as String == type.identifier, let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MediaFailure("无法解码 \(type.identifier) 输出")
        }
        return image
    }

    private func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private func pixel(_ image: CGImage, corner: Bool = false) throws
        -> (red: Bool, blue: Bool, white: Bool, alpha: UInt8, r: Int, b: Int) {
        let x = corner ? 2 : image.width / 2
        let y = corner ? 2 : image.height / 2
        guard let point = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let canvas = bitmap(width: 1, height: 1), let raw = canvas.data else { throw MediaFailure("无法读取像素") }
        defer { withExtendedLifetime(canvas) {} }
        canvas.setBlendMode(.copy)
        canvas.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let rgb = raw.assumingMemoryBound(to: UInt8.self)
        return (rgb[0] > 170 && rgb[2] < 80, rgb[2] > 170 && rgb[0] < 80,
                min(rgb[0], rgb[1], rgb[2]) > 230, rgb[3], Int(rgb[0]), Int(rgb[2]))
    }

    private func verifyMovie(_ url: URL) async throws -> String {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let audio = try await asset.loadTracks(withMediaType: .audio).first else {
            throw MediaFailure("视频缺少图像或音轨")
        }
        for track in [video, audio] {
            let time = try await track.load(.timeRange)
            try check(abs(time.duration.seconds - 2) < 0.15, "视频或音频时长不符")
        }
        let frames = AVAssetImageGenerator(asset: asset)
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero
        let (first, _) = try await frames.image(at: .zero)
        let (last, _) = try await frames.image(at: CMTime(value: 18, timescale: 10))
        try check(pixel(first).red && pixel(last).blue, "视频首尾画面不符")
        return "\(first.width)×\(first.height)"
    }

    private func verifyTone(_ url: URL) throws -> AVAudioFrameCount {
        let audio = try AVAudioFile(forReading: url)
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        guard url.pathExtension == "m4a", abs(duration - 2) < 0.15,
              let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 16_384) else {
            throw MediaFailure("M4A 时间或格式错误")
        }
        try audio.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0],
              (0..<Int(buffer.frameLength)).contains(where: { abs(channel[$0]) > 0.01 }) else {
            throw MediaFailure("提取的音频为空或静音")
        }
        return buffer.frameLength
    }

    private func verifyVideoGIF(clip: URL, audioTail: URL, portrait: URL) async throws -> String {
        let visible = try await MediaVideo.gifDuration(audioTail)
        try check(abs(visible - 2) < 0.01, "GIF 选区包含了画面结束后的音频")
        let preview = try await MediaVideo.gifPreview(portrait, at: 0.75)
        try check(preview.width * 4 == preview.height * 3, "GIF 预览方向错误")
        try checkGradient(preview, frame: 0)
        let trimmed = root.appendingPathComponent("trimmed.gif")
        let progress = Progress(totalUnitCount: -1)
        try await MediaVideo.gif(portrait, to: trimmed, start: 0.75, duration: 1, fps: 6, progress: progress)
        let frames = try verifyGIF(trimmed, trimmed: true)
        try check(progress.isFinished, "视频转 GIF 进度未完成")

        // Read the emitted GIF delays independently. A writer clamping each
        // frame to 100 ms would stretch this one-second clip to 1.5 seconds.
        let fast = root.appendingPathComponent("fast.gif")
        try await MediaVideo.gif(clip, to: fast, start: 0.25, duration: 1, fps: 15)
        guard let source = CGImageSourceCreateWithURL(fast as CFURL, nil),
              CGImageSourceGetCount(source) == 15 else { throw MediaFailure("15 帧动图不完整") }
        var ticks = 0
        for frame in 0..<15 {
            guard let info = CGImageSourceCopyPropertiesAtIndex(source, frame, nil) as? [String: Any],
                  let gif = info[kCGImagePropertyGIFDictionary as String] as? [String: Any],
                  let delay = gif[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber else {
                throw MediaFailure("GIF 缺少原始帧间隔")
            }
            let tick = Int((delay.doubleValue * 100).rounded())
            try check(tick == 6 || tick == 7, "15 帧动图的帧间隔发生变化")
            ticks += tick
        }
        try check(ticks == 100, "15 帧动图时长错误")

        // LinkSession.makeGIF uses the original full-length overload with progress.
        let full = root.appendingPathComponent("animated.gif")
        let fullProgress = Progress(totalUnitCount: -1)
        try await MediaVideo.gif(clip, to: full, progress: fullProgress)
        let fullFrames = try verifyGIF(full)
        try check(fullProgress.isFinished, "X 动图转换进度未完成")
        return "视频转 GIF \(frames) 帧，1 秒，240×320\n15 帧动图 \(ticks * 10) ms\nX 动图 \(fullFrames) 帧"
    }

    private func checkGradient(_ image: CGImage, frame: Int) throws {
        // Independently decoded 10 fps source frames 7, 9, 10, 12, 14, 15
        // at 0.75 + n/6 seconds. Allow for YUV and GIF palette rounding.
        let red = [152, 127, 113, 88, 62, 50][frame]
        let color = try pixel(image)
        try check(abs(color.r - red) < 30 && abs(color.b - (252 - red)) < 30,
                  "GIF 选区第 \(frame + 1) 帧颜色错误（R \(color.r)，B \(color.b)）")
    }

    private func verifyGIF(_ url: URL, trimmed: Bool = false) throws -> Int {
        guard let gif = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(gif),
              type as String == UTType.gif.identifier else { throw MediaFailure("无法解码 GIF") }
        let count = CGImageSourceGetCount(gif)
        let expected = trimmed ? 6 : 20
        let duration = trimmed ? 1.0 : 2.0
        try check(count == expected, "GIF 应有 \(expected) 帧，实际 \(count) 帧")
        var seconds = 0.0
        for index in 0..<count {
            guard let frame = CGImageSourceCreateImageAtIndex(gif, index, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(gif, index, nil) as? [String: Any],
                  let properties = info[kCGImagePropertyGIFDictionary as String] as? [String: Any],
                  let delay = properties[kCGImagePropertyGIFDelayTime as String] as? NSNumber else {
                throw MediaFailure("GIF 缺帧或时间信息")
            }
            seconds += delay.doubleValue
            let target = duration * Double(index + 1) / Double(count)
            try check(abs(seconds - target) < 0.011, "GIF 第 \(index + 1) 帧累计时间错误")
            if trimmed {
                try check(frame.width == 240 && frame.height == 320, "GIF 尺寸或旋转方向错误")
                try checkGradient(frame, frame: index)
            } else {
                if index == 0 { try check(pixel(frame).red, "GIF 首帧错误") }
                if index == count - 1 { try check(pixel(frame).blue, "GIF 末帧错误") }
            }
        }
        return count
    }

    // Synthetic inputs only, packed with raw DEFLATE to keep the Swift fixture small.
    // HEIC is a 128×96 red HEVC Main frame. The two-second clips contain a
    // red-to-blue gradient with either no audio or a 48 kHz, 1 kHz stereo PCM tone.
    private func fixture(_ encoded: String, _ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Self.unpack(encoded).write(to: url)
        return url
    }

    static func unpack(_ encoded: String) throws -> Data {
        guard let packed = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else {
            throw MediaFailure("输入样本无法读取")
        }
        var bytes = Data(count: 512 * 1024)
        let count = bytes.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            packed.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, dst.count,
                                          src.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard count > 0 && count < bytes.count else { throw MediaFailure("输入样本解压失败") }
        bytes.count = count
        return bytes
    }

    private static let heic = """
        Y2BgkEgrqSzISM1MZgCC3Mw0Qwib0Sk3tSSRAQJUMlJyiqBshoLM5BIGJJBZkgSi+AoyS3LBAoxALJeZkw820QXEZ4SIMoIUKgCx
        WmZmXhpcrQSQk8oE5WWUJRsWpaaAeAcyC4oKgPSizILkfCAtkllckAq1tAGIE4C4DKjemZERxJwAlpD7wPDn748fDAz8zAuA5kk4
        MPIw/v8PUsAMUsEMQnKTGiYsBEpqOjEyosksEFBITJ20ZLL2gSgmkACEEFgEVM3uwniwaIuSA9ASgYLMikyQbcwcHBxASiyzIBcW
        VkDfMjM2AU1j0MhNSQSFlIwG43rhhqdGgf8/efX/O/T58PWCLwxNOgk/vZunvAEA
        """

    // The silent two-second MOV has the same 320×240 samples as the tone clip
    // and a 90° track transform. Ignoring rotation gives landscape output.
    private static let silent = """
        5ZfNaxNBFMDfJpWqiVAwQqRRVpsmqWhJVFriQWIqsQeFetCDWmWb2TShu03c3aQqgqEVElDwIPiBikLEDxD/AOnBg9hDL/Wknrqe
        LHhpD4qiEt9sviaJ6D3zmMl8vX0z837zdrIA4EoYFzPnDVEEsEGltA+r6XQOABQ1lyTQJPYVgO4lEICmhgjNWq3tCPxTbJhKhiZN
        Yf2MMWXNaW+3hvP+Taqj5TLTt9qYV4jU216ZGDqWHlnRjcbTVbuWHVuvSlISVkSVtO49gHkMrlTm2ZMkikYralLRcikis5rOk9iR
        HpWmiSKjkvBWTU0nsN+VUy2jrHt21wwRNJTVFJE15DgsGVLdDnhJxY6HaHKC2b6z+hzFcko3JhSsP9ENnTA6t6RcPMS6LBY7Nmb5
        HjM6aRVGsTpa09hyFPWHQoOh8GAoGBKV1MSFvUP7maW5LYcHUWtEiL52lD+BexLLj8Khn0IP5Ud/hMha9HFegHXJxblFusKejKRn
        qiug2a0bFpLaqlwAXbTuwdXHmf7qmFUSHLvErIT2/8L8myl/tLT/V7bqu3Qjnm7Mbz9Nj0SWGPRouJ/rMxo4T7xBFyXQRcPooX3Y
        v37GOgab51Ui0eP1XS5e3bTmfgT9yx7oGonn4aH3fps8yL4f76x0lvpTLs7aL8cCsKGwAILjgwn+4/52Ge+4zedZ8L5zCH47gr/H
        IfinCN52xwQfP+C/1sEve5D6bQ6pLyB1YcWEfg7D3U/DfWtfHm5yCP4zfc8HTPDyCJ5e8AcR/A3+wG/sRvCupAl9HIIP0IiPI/hr
        HIL3I/htz0zYySN4GvGFUh4KHII/guB9eMfv4BD8AI34Fwh+jkPwkwg+iHe8yOFf+gEa8e9Kd8NtcuDLy1edleabqNMv+DBe8GIv
        f+G+i4b7Nwz32ev8hTv9go8W8T3PCfg/
        """

    // 40 H.264 frames at 10 fps. A white circle orbits a blue-violet gradient.
    // The UI sample needs no camera, network or simulator video encoder.
    static let orbit = """
        fXoFVJzNsu3g7u7uTnBIYHCH4O4Q3C0Eh+Du7g7B3d2CuyRosBDc/Q0557yT/Peu+y023dPTXVW7qnqmZQAAAKaZ80d7B2dSUgAA
        HPCvEiLBxs7OFQAAWNu4mpsA/nog9gEAlBwAGOD1778P2N+9/vlaCPB/PuAguQBnR0MrUF3H2eq3Toj/KQ2kF/B/6/lf9Z6Cmv9l
        AKWpibMTqCQ0tXZy/u+If8v9PRbc3cbEwhBUIbUx+Sd3WhByAD4vv18wmZtYO75WbMytHV0tTEz/7ImoBmqwkzS0NbE2BXUCp7Cx
        sDUDtWO62vwW+qeZjP8RZAIS5OJoTfqnIARRQ2fD/y8HQGnyLzmEJo6mZn9QRvz3uNewNDk5G1mD6tlOzk4mf/SJNnQ1ZvvTTeLi
        coq/ff+KU5CLJEFVyf/0wJIF9ediY2bjZWZjZSO1tjByZ+fi+MM03JdXR/CCeomAmQCwXzYBhB9AZYUsOTHmrCIpKeZrDCFf/ykK
        aDSLgwGgzfdFkBjDn25vfw93cv4di/+YA3Iu5GsdE2T2n+2vIAS1Gf+jjfbfZT3oPY+/gwQJijjA//U9EHpAOAHhAYQWEC5Bw4j+
        lRWAPRDuQagCIQOEUhB8QNAFwQIEBxCMQAgBoQyEShBm/i3jNT9HQSUUqFwAlZSgEkQMDA5UDoMwAsIACLYg2P9blvar1//F0dju
        v3wgml/zzcXE+TXvcEud3BwBiKr9IP+bgfzPDXL/G1A7rNvvHCPjtTExBOUu5C/TEH8+/WdrdlIlFlFIFiN2nQW28lghspBeJhpg
        Z5BA38l0EFf1zUHVcX/bgkvRY0HqeRkKs8J1LhmSBsRsyWLgVUkvXdQUQ3BxlLu1CXkeBtt4P69JUDoPjkQCWslaYUFC7JYXZ6vD
        zKYIftABMH0JRT6UGK6Ukm1YpNSczrJBUe4lY8AMzdnGljyt61Baxb1K/WG8+qq/Wr/o0wdJSJF0a9hmCJHUwUJ08Mgwi6w4L7xo
        BZkhDGlUSDu4tLV5qhHZZHDTtXx7uAPi7ob7qx28TIWLL62Dl7s9HvLoruPvWLaVsW15q6uuCEuhxUOYe1TgAH1RSx9g9f3ZFs0z
        HgyOZdG93fZHj88Gr55Ip8NtabNYqmIespsvCxZ8WlZyLqsHNdnRxXnphmnU5Mh2TpGpjGjGyOSxzucsbPIXwppweJC+V6bJs42p
        rPZHEH5ogFS/o43gM/YeKchSoFMVJkqmNpgue1fBqWhZJ/CwWiFk1++LGvc5q1WatskJt/5H+XkvgWC1b8JEpVqE0JQrJUMMw8eh
        O6c70jf0EOAG1PbOPZe2LDq9cNR+a1IKQocSx7zULem/sN/A8Wnb9iYAMrKjfx55fcuiajdQyPnUUvfyJONf4CSoqjY4eSPz80VN
        a/uHHJaz8dN05XkKMr+02AfbNbvjhiPyA6WtugZ2+Wdb4IbCOpFl6idvBjTP9rpTO2j+CfoQ+Pv8qFHO2qBQ3A9hMz0PUAYBQQex
        DC2sO5Gs9lUCdlpl5HP7sFz3hCrX8CI/OB1SBeVn609ZRolP81JjeapRdH0SUadOIdZDF2EChumiZlA9h5qdzbNKRIjdPASvejQ0
        GUaO+VZ1mFLsNOQalYoW07V8UdhHuyKqpPhTLx+oVMOl6XZp797EFB0QOg99m0SSwriF/sRcyOG3nZmIrhIkcKSFY2HQkT7e+xZH
        tKdK6QCmJNLdZr9ovHsqtCJX8Ctwvj6w3uhz0Zr7L9KxARFcq+gjzm1Bw5ahbhEeio69j+m04zqpCTZk38cULq+PWFAjElVXC8Tf
        S+wvsC5gUz0qaCLSest9t9bArmCaaW3TmX9SJ9Bd7TR6x3HTjPloKZdI+jgQujPpEYcwn42DXBc6VLS8nhkprzMkJ7WYcXC8C+Zn
        ZeI0lHR3M49T8HXtsLDm/vHxvBW7rDL02tPAdL9LcZy/wDCYPCm1k4cHvb3iarRIGw6mSX3TGQJfNnSYK9FebdiIJMKyNoRvMZ75
        OUSvICKGsxLf0823OKm2yx/iRhxRDy+FnVaNT+CrU8ddy+0kii99KnOFss3pL/fSd1Aqu6FbAcun721JpyG92jS2xUKbcOqD2aig
        LFufb6DSKvgwgt1CGFWLuMJJwCA7JKQSpjJugil9eJChaIHf03JRiU4FfG4Y1dgeqaOP8nMT/ZUXBeWf6UTzXFVuG6QuNPNGFJq8
        caLWjDDJ0NsJpqBXpAP5cy4xoJzlhdEVbJ66tYbrcA0x6VEUn0MNG/fe4XZ2yJGJ4kxG4XSvDB2c5VRihngpTaUBH+4AsTNQrFcu
        HRB5d9Q5jgZrlVqNXpDfnkaeaWrbKXo8InEbxMv5ApGaxufuHuuIfhKqO2YxR/XEfDa89NBdFfdnW2P0MiPcoDA5c4OnnRSC+7A3
        pklbk5XxoS1QDUfrww4P6QJyt444wcVRzBa0ycWvXfgVpaKBZdDnnzcwjSjUwodJsvF6QZXfctSk6nCu0SSQPLiobruY5k4q6yEk
        ENAD5sknxRjC+1NKlTx8l7IRSHzcfRdczVA/4fhR2BSsdLaN+WFrOWkafYdhPcLVLDwSTDqjtt5YqgeTSlO6F7KV8k3Kk087wfwE
        IG/mOPdxm2tsLa8AzWCFtgRkQTUwjeEUGE8XeNlF2x2SCmNzmUkKRqP6VPiLBw+am4EnOd9IEx66y9F+yqNCN8O+tU3ihlhim2F4
        gI9NqkhPjtNNeXjBBKy3RGaBFXe+3V+fWI6OFpcV8IUQ6Zeuy0GUW+S3su9SyYNhsqTNB5XwtLyNvEerEsIzgtIKdbVvl6Qzdtqh
        2PGQMk44dY6Wra71H5grPuJK8V0GPHKPeVFtI/RgxRZRkYSpSxV0otgBCkXXdkA2dwDTeAVQP7KnoM/osfLCgtE6CqT4byjpOScx
        JAIjY6IsWCmkAscGoUJXgJh0uEfmZebPhffatz/na5VKlTxb0umf5OM1Ffq3PvrBvmObf9vZYJjIY56x6mgmgKxlf02TDJEfGx/i
        XpzTNapSkISsQ50OOZqvUNuRTtuirpkrg4QvJEht4ZCf7FdJ1DnqF0+TOD/z4i6RevpARVtGKzY0QhnyWO8JWrj4YgmRU0m7tZlT
        RNdUdXqfRrru3D58HAIROASmSXmiessWgTl3pQkpxiDSgiuNzeFBZxVH4zSVN4IVjvnJGbDKuCTwAeP3ssbQ5424RvquD4O1qiPm
        C79C0RVsNfYW7zciCSd2mkATvSVPUutf5cAr3i8L5N7v4uJMRGompRVhtr5XLz/bfImisodl+lEzNzAVm1YY2XLSz/2+MSziwSWa
        6OkbI7l2cLM4MeOzcQAUXi7Rl16mTV6EgMrgT11btyrYC4u9xoSzzsErwh0xZUHMeUP3WtC1OAv+LWPLubALLL0PTjIUCiyd5d92
        VQalr63YE1AQChAuvouKOdC0oyHwXfNW8u0CQXRvgGma7ag+8XS+6DPNMMcqPkQkpB1uYpRl2sLi5kF+NrMxXWQyqIyJiDZeRAaq
        43bMnmaxVHCeK7KpF4ehn1zpenVOBA0zmNaTTd8l4lj3z3/kY2nO+9QVMO4U1b/8S7Lsm3W9ibIRNJe94864avZui7+pNrzxB62R
        pHk2kcTetcj5ckDvCg3EYztHn06pRLZrxVbhfQ2f5ubi0bWlm1jrlbhbJKqyX3xE3VzbBFqHf+XLkNDKL8I1AOsC8j3Z0r6DJ1Lp
        5UswBNTSNdxSBPHVBi2mojCcdjhj6C7zm3uCy1Fy4Tc4ZG82nc3F77KKJXGYS+4bdBwwHfFA1BuAaRaPqD4/Rg3AmFhKpfh/YhlB
        xRpK2ZEc2UH0D7olXOXq6+UpG4xR746q7bsWgb4Fwk69wehd5ge7Mn0P20d7F02DuzwoSrwlIsrDdrX8DicSSpOD6K9zo+1JVtJR
        U0vy4NgXg7TNUE1JiGf7DGlGDmftZT93FPW5n8RSJ8ufNocopfhAZmhXtu5FIjBFSwodaS3tXTbRL0z3XHgq1CXQ8furPQyB1zzN
        ZSsZ5cgVFqzEkSPXva4kgWnu0ZAkz7JFAKiZb+QkVlxWZA76tkop6TacUqvWOXkeHDwKbFi70t6W4TAlj01pHusc4mMenT9JndUg
        JaNZM3Yk1z/IpAdEfObXwf9pXrDwsztU403at+jGu+VmTRXnoo/WmCr5LDHXwUMKqiHFRgaSFzRvdQ9vizmXv1kTjGnoTEw+daJ2
        EtldhTZZ9R5FVgnTeyIyYlww5O25hUbR6LDdyWTdJo+LpDK9Jaoo+fh2ZzAdKaPAxG4stQRHeeQssnrT10QJi6qZchC2n3TYYnDx
        2sZIeWG9PGwDm1YgHLfFO3Kp83F99YxukMHSh3o+yga0aMUDpoVkQ5K8gBIVIDrThC20i2EvFPK0+lnzOBirmxWenn1RMpq4L45m
        5AG8+hM8s108NkEysaDZqeAMSSgWGkVrG080uvUK4QpqLZ1CIPpQV/+PZ48AatwplpJMPuiVNzt2+zKIUdEPp5m5+hos03CppOer
        LUIZ2NsdITY/giWDj+earjwX731X+laueNcNNUlEHSq0tqB+wttUEPtfMqEIZ5VEkCiXXjstUCk807jBhvZHS1msVpSabKQewvSS
        fB4wdQZ9xX41sZz9HKHbUlqJPSs0pI9sY/u1itvuzVHYoZkfbYLKxUxpoe3uwo5iBQXRQVLl8Ldpk9Qw8Nlh75R4UxVuAoYqKvg+
        pVCJ+O9BAvKSde/h/Kt++AaBEuIXMC2lCuQcUCoDIHVZaJMhPyux4g5EnQUYhyzVbBmLCLLSFwYoSiKfdHls8NKBvxcihPeLGZ9I
        Bzdh85N5CrSkVmjR7o+paYW4mbQQ+Q7takmKxGsodHwQAiBTRuIyrOjyMUo5XxVP1/ZkH1t09Q+ovJHGjNucDFKWF8hyqiLgiBEb
        jGR3Qfqcy8OInoHslkLWsq17rT78bAZLItOKyivRz7zDtAMbBvYsJOg0FfyBKJieBbBw8P5o8L1Aq4RvNVrWo3w4o/RsuhRsGAJS
        0gT1vRm5TMrbRiuHHbU3eosa2GSPbVAEM5+8irircUF8t4FpJV0gvnfsKaD9zYzTAXuOLWSR2mnO7Fj00vR8UvODgXFpB1ncm2Nx
        Ecax97u5MqwkQ2AzSiQqOnV2DT0DI0SclsTKLDjkZvkwvSPvKykqQ30TkPKtYHqbAdJfzjOy4hVYvlqKR2V7iZL6raTlorkn95YF
        psWuHY9U3T0GC+DNVlHYfZQ/K7UuA3fjCYWdbG1yLm1hV4/vaY8a8HnOXdCDi5nz9WQuJt/xnsqNRLhNI9VvKE95abHZq4bHuVUJ
        kU3uMWCHV1fIitSx8YLDbuyepC8xIhyRxm1ppvsxiABotXr9gLoGpjVPgmi+TnQApA2LmKxln4UZ0cDaJ2uvEMWsFc28bS/8hd6v
        si5oyopX88JgBIe6xG45jNKSkoXZk66hD+Hv506wLzeMtFREJh1m1qApLyN4nM97VPZVKLB/OBR71WkZvgik6H3ZzCXJkZue5SD5
        KrVFY5aj6ERzQ61iq/y2pxcNcRW4p7WumClVmjTnHVPWEOCc7TFWhyBaI1lNjGLFB/tYWEaqNyJvyJmeRpHuPmV9o+0p6yjVqwD/
        /r4Prgzm264wYhFT1a1v4ouhftsmlI2Kaq/jWO07svYwWNV03JGn7fMrZgJrpJx1/nb78q0qDUZhXxDzcmDa8DqI+e/pDpCYad35
        hJHpA6TgcU6t/YY0OgZxadDZau1F0NwXZXcXmjf9jaF7C+eN2VhlWyMYNI/S41f2fmAoqotXf6cHOHULZ8eYqMo1vUeEQ8WLX94y
        T2Q631pmE4vjT2y/yUoSCDJ+4SuJw6Ke/l9HfDDMEkmkXY6QgBuDzmhl1XoKUSkoDluCmIeHPFdKJQtwLjptVJ3Mt5TNAUQnK5kU
        pJwkr0c5KcC0pZNXc18n4GukADakBHI1wrCqODxqG0gZ7ujfsm0MCkXQNflYTKRdF8RQr7ndKgoz1rZR4wisBlv82StrlrQMdxmv
        jr0x1dloIUsiunnB+9hs3ykO0cSzQitO/lz+PHtknPMwGzL7djmHo7qrsfloHjmQo6kFUYJeanVfm9ATU1ZU8+AMVxqJpdSs4Lxk
        18EOSg5kWyEwbf/l1bbfkwUCNF0ARLYZ6GBfawhphui/r/J6ebHdOiqVDbDXBMdXxH/kWBr8VPoA6A4QGtSk7uFdb/Pmth27Fs15
        RzZdzlPty3s6vyOmzsliW7C7yIvx9NlRa2Nmd59QZm81GJyQ5QsSyye4BT72KvQIc74vtJ1tXE9hQTICHAgeNUFewy1xXyKumz8h
        R0XHaVVaQWJB4Yrq+RuUYv9yIwMZ+gmYduOP8vLyQq38aic4VzIAQOypgpZFtpOwaUMLfsEArmSFgl+Zw1Kjfd7J4U3I3+7wVJ3a
        FlpgAEb8SXp5bgIIFyJeJjGL1iTMnCouA4RHFZY9BcNuDf/+LagNSS8vjcO3KnJBfrxPvghGQyU/9Qf37ZB/WTS+YHIsSL0mMB3m
        T/XMIPUMmqnhY3u7yiPxS3h8BcMu7MJKTqox4igzIUkbGHHTa9vRshFKSj/s82ujEgrzbw2kHX8RvQnP1Jk9TQvHtbaNa2Ah82p4
        PUsxBabj/CmcOpltroTTnxtdyHRjPPT2fOxaLoAbifpKWCRP/WDRfciOUy7yqfg9HjvGVkhWGniZeDCD5Lbv3I9q/mkmkpMgtARD
        qpAyGeGIGuSAPYzw7ToqiX6Yi9eJYwNMp/lbEQCM6jPDm9YDuy8t/pi92xUu92KaPQ9mXqvP9dxiHED+3VpIf7Z+pqFN4pEoX+M+
        nbc2XXenY0d7dpi0Hp4ISi9zgYsSPSIbe89Y474mpWGrlAidEBTfsx4qzxnPQAr1gOncfyrU0geYdzLpTeY0qlSuNOs/gxuIerVj
        MSSEO2XCxoom6JHHBKvXHd+XHW/gfyuzCvCfkp1ENuj3sWSVPJOVv0jKuGmpIqTQb5qAjxW6t7SEB2kIBKZL/KnhwEc7R2T+FlQH
        Y0CyXon1Z5i2wscUhRHMYnF0KNNp4rSpOdnWEDRymcpZp9t3yI1624cou/bDWE2VmMsJ3pCvBrmws0yd3EkLRcx9Gms9KrshES/U
        PcNaeACeAta+OWqnTL0jANeV4qYmVtDQOPfngOzG9etpbhEwXf1vprTlcDtSsG8B7Pu/ghEbXdvM488WsT3W7L9ajQDUJ3TPxoPy
        aQ/rzeZuGNqcXQrJE01t5WtJfyqyxxdNVGTHdZo6vt86w5jWiAwZ/j5zHC7b3Me2nQ1WzQ0tdeAh8ihUd/sYWTqX3y782NWK31R4
        4UOYJ+WsVK23pyOapzFNx0vhrojWQrvMs3GtiURxZtSPZC5gdF/Z9npyCEz/8LelpTLFc9AS43mCcCFcK4JKxUvc/L2CUpSjZPO4
        OaZKqtW477SgP5yRi1/LGrNzhUh4tFdroyzNBuYQOCjhoRhpMNAYdNpWFJ5GKOcEndGE1i67EC66QVyNWlKS406QxBDflelbgU9i
        Pw/VULrlvWfJixZGy6X45Ssz98MOd+YykSfnStaW/WRVUfp8cfyU6mwZ/CugmzFswQeULADABDDd7e/4fteNPabI+6JMCPFRHfvj
        M3aqLSqzgzR/YetYHBiYADF724j1r0S6UJ3AHcIEHfafQRa/mq3v0hlOhvFSui9zXZYWq82llDavrWU5+IxpsGldbVYQH7oITKRu
        ZV/svY6t9ki3zXKLH5wtB7Z/+SsAD8weWu3Eh04rOMzDb4oAkE0wq5HSdDkdERRuLw9mDEkCRCf3YAaNCMaqjS9xLdAZuKG33ebl
        XsSJCBJTtLRsaNDIippLOhXxGZu6W624Ur/X5+nBf/sfNxDDT8huUqZxs+Sl0QsZUwEblada7WgPtM7PqyC0h4vFKMjz0G7e6lU5
        4mjFMlt+dk+aYcXgGEdYZTh1PmI7iRFVxulGQ61gGBRiUjPaJetzkyCyX+uHWmFjHEpSyRTOKF94sz4DTnU4eZ8bQn45ZLN/UAbN
        FNiKs8vP/tWi/oKGrFMkD195ljkd5aMyy8T3R4F8H8Kfm7cq5vhSOiKTNrsKsaihxe5wI7NG+ovEQEh4Y4pK8LeJB17b9tTGyxZi
        HxKic446xzVPUDA1QnY81IbifAyCEMHiqB/cq58+vu4jX4DpyX9zjrxgUwsmd0iAtVIU2pB4oyz+5d5D4HBn0JoeQ13vCD6ckg9/
        W/27TPR81eZjaMVb2anROaawyToy/5swEeIZ3qIubWx67awegnuEGcXziXUWrki/YjLsViQFVQgGND6BhDWNaj7G5VO0SH0nzZbC
        K58sZ0oRvuf3FZYErpT5PuNKSUk+NbLCfIXG/nsTCkMFj3a+91rwy7pB009u1/13+iWTxi+MLaWAN/eF6noB9INZo2ZlX4U4aMDh
        8GE26KczGUdsD/0yb09vA8xZhJeXR8f5vkG49X383AAfLNMvjasCH8LhTFG+dNlxB0vwsd0d5IJBYHrx34nchVMI45R3NQdQ3BOe
        njdBzsGnhZK/wJiMHgdi65bTd15QhVHalrC0LjLZkYbcBay/hQYTXBf32SvSYWazgD8zd5MeWnUzf34oppcUqfaLjES/M+gLaSuO
        UHTwLo/P1GxvM59jyH6PHkd6Ygz5vjcyvXecqUL9UkfcbVLZfrLpOa+Fm8qgA8Z8AnGedbhNR/uiCbKgtKA/f4n6qNKLPhoMsBgB
        RJrKV2QNtviJJPmLEpfmDApgCNpsgQHTm/5mgttQcoXEX9s0X72f+Pz2Z32PWQl3Cxamdmn2u8p9BOPLZNhNGhyEUHtwKfiLxHNo
        bWDeTHyL95ujQ3zCA3olMdWX2TaYjfpF1NH9d59c9fhzOsCU0DizT1yv5f2jIwkj5PBHqHz2ORDXMGIaLAQfMsFQAacaUpN+DG3v
        kBYDzDSYsepCGVkdj+ETvjwq5k6WcQltTnxFi/RkyctDxlUYdnxRNdUVJWySEKAZJE8mdM3vKo9eOrUqcrvKM65LlXTcoMMb2yqK
        PsHZ1btF3qGOHLS3YhC4Xbxeiloz8iaFy35bXXBQVpAFNTBydJNKepYSu/B67wJMH/rbCVC9eJRXppKBx0MD/YKbXh8ADZmp6zg0
        9NhwgfQU3hClE7Qbk9J5/duLDNAYLnWypiX79rvPLV8JVh8W43D6xOnSwYzf7FOZNjbMYDLlWAxurU48GeEElBo1u/38dADVLN3d
        wqifJVZyHi19PY40a6NZjMOAfMDaL8ZJke6FE4FW3sSaTUQslaDds/yOkFDQKUZmom9K9P0kJr4ms1ecE3oiJi/ORMKkXhaif+Z0
        MHTg4MTcz3Hb6xu77B7rbl8xCYzX0JIC0xf/ZOWhP2san03cQqpacnr6fB8amxIBawsu4wp9upnN4rsNnCdVy5K7op4tR97dvJS2
        6+R2gmy2BX9fPkGGGHjzUvTEJj8VwKB/EOIbybCTc450ZfKZ32zCfHAvZZ+XLEkyyI/oUAPWKsy+N8Y9ZtTfFM/Tz7hb0sZyah5O
        APN70ZGwJ5naXLE5dsXwIjEcuaS8dCg502hQE8Uh1s8mfO9BxM1Wun1fq5UR2kYhJbL+UZ+ORnkWp/N7DHiwJibVDGtu5P33lLHT
        ggZy95+OPmuWsR12RcGywAXZvqtGK2zg9Y93kJabcCbfud/CHt6p78aM41mvJbDQev8ODJ4cEnoL2i4lGCvrhquwiuIHHhDnhViB
        hOf1CPASmL73t48+kaawkibgn8ns1nO9N6rgbp2sHyxuxUHzDGXwXDSbYiKg9E18GM3MkOtyavKdVXJ12j0JScytuhP7VLAvCBw2
        Ao/MjS7qsxSDUoYrONULAyBVxbHt+s1XlCasMfR6dhxmsJwavAu+Emvw/Zl1jCAaUlp9qikidHMWn4gsRZrkdXFkcZDwfaPNmroj
        xVK0/CzwWIxQrg5lL+TSrl7qRoTRo2zilPRJCA3cEQf9iXc0t+MBA5MmfgsKHyyXDnVZrvRnOFoHO9LAo/bO49o7THZdFd4gi/I8
        87huRN00mkQX0QeRyJLXm0Vg+s3fi8da/RtI7G0xpkrm4w7I70P3Eq2fFcnS1Ulv354bZRrLZslWHH3GK8dOfwuuZGxJ/ynTXkIT
        P0w9BI3Y0notmR3CW7K3IfnsJfoiHHsYZTfYoLv/bJrlCuqjUKwZzVMAHVaz4fYZSaKd2f6EpS4sFjw4PeewH/VWdYwU40+FUQy3
        We8O2NOMD3Phdjufeyw8h80WxifplsoQw3AsbbPbk37Vn1jCBKTZoBNWrO6xh5chWCT23W3wPwiwjLrl281ZHdTiy7cPsyy0ZmU+
        1nKtPbsVX2I4caJnrEpeQLMV6M5caHnqRRZ93VoxPZFHeMgrXZAe3vBleL2x7gemwfydAFAbHsrM6OWLkcXLV4PwjjD1bogOhKGc
        5NgDG1Dfadi7NbfdqVaYkrCMEchiZH/IxHjdrnfF0pDX+irfhFGtr2RhJTLiEGh6ht1GtHzeFia4raI0W3W1AjRAAGSIVLf4+7xs
        jtgnfwUoCxI8c6Ax7XBdnEDwqGGO5MV+QHF4P/iUb81eQKe8akSoFW81Kobs2n0dsogfSTcqmUARwZ0Mmfd8d442Nl49SRoJTjuY
        mEK/C8f2eg09AEz7x7YDY9bIxX7WSDQ94oCcRwAFo5+UQweyF0CCVY4AphIHTx9fk5EyM+WNRzb3AcHuJmj9SMx07Ql9jnJRKmtg
        fVH6G+pVi1WlZdFd71aP1i9TjVV49YFVjbarEodWeFjSi9FcWsZ7O4S9nvan/RFPOrvoFxHtwCoCPc6QsmR2TKTFyPpu2+vnHQqh
        FvSD9ALWrjnhryh4bPlZAL/DBqLlqVrrw2gm7v2+lS9dBTnFL0/IG3QEv8xf76p7gGn/3NY4qoaTH/PrBAmXjL4hkUSy5MiRs6cR
        SPFu+Pp1HZ3K6iWcoxYVccV28FLSFHdp4qPQnTT7So1zhojySmCbPYnWj1Sq1JQDAcye6DyM8NNFtWqXH1FlePsOgNwkufLIdpd6
        aGinIIoAC5fmAwDJR3GLq6i5o099Liy2ep+TzSW4q2+2NCFcc3fJs7a+Z+xzoXdg62cRCTLD/rJRNK77PiCp61ha/6iMqgom7nJo
        diWI8RoNS2Aa999ZBUD9wsn9zYbVEzFuJBlGH/3z9t6MSKOdHU68p7pVb9V5SX0EbJueaOwplTbf1v7YwlfcwjvhuhQ/8CwJp8fw
        b1DrWn6HNge9mny3ih8XhskjkmBjdg8wyO+nXn9KA0yT+Ic2fN0eoauImq4wGAQNZklCwgQsyAQan1UpFaVM/nKveT+rT8tDo6rf
        6k4cuuuWhdPQx011v8dC6ojQwCPstE5HDh52FbTdOxqQGUq/i4Ftt53Tz81BX1UNAXT7/d55pqn/k12p02ZwAg2Px1D5PV9S+Tv1
        s5WbUnzLCTj37kF1RsxTgxkKQfm7Nzsx0HjdEoGf6UIGYamuQ1aU3k0Yt25bcEQ05mZgh6Glr8O5zImEiDss7JxxmhKPSF+rH77+
        jkIdmPaPXQ4gsqVkDaulCTuT/AEmKPpk0ZW9qFLuoYWV/gO46I3e6VsFFdiK/a+6UsSWdNPvFtyC9XHoC5qPU2RjPL/0N8d+68kf
        bQdugkQLA9P+sSUBaN/zdridP0UOJCtYUlz3dJ+W7prExxkFhJbcz3d1CA5TY9GX299EzNI5LkJmkb1F+38=
        """

    static let movie = """
        7dxvbF1lHQfw3+m9Xddu1YlLvIaODFd2L0QJi0ME/IPDlJFAsgoIJLaz9t7RhXXDtdsiaeJNqewmQHxh4p/YxsYZN4IY34ok8kJt
        yHihr9BEsxpMXGIEmrDRuwnznG6Du11ATWxGbj6/c0/POc895zmf85zv7csnItbuGP/GQ18fX78+oi3ObldsHd2zZ39E7BrdP1KO
        Cyp3PKLj95FE9nm7kgvPuvj4lnjPyqX3fmV879CD6f5Xxh9cumeuubf0vvHe93mn+ybZn1eXDnsr5fGxdNtT2TU2/vYV5/pdurbt
        gdHyzqF0Z/1o+eJnL6XrtvjmmaWDT4yUd+3NdkZHdu3dv7NcaTxz9ZfThj1bh3aXd1XSk9ouG925e0favnb/6FKnjcyPn++onHa0
        b++u9Y0drfri0PjQW/1Eb/lsPz3lvZUdDY+8+tx12Wv56dj413al++l2rNxwzneH9g9vahymvr47t2UvPVvTQXo1tqa7W99lYJur
        cCYbiOvSXm9Ntjy36sxfo/BAuv1T8oXTyZrs/WV/klsWtvykmkT7yNFHjmbCNQ8NjT10rv9sLYyNL72S8/dcG5HP9ntS/XBDe+Na
        Tr97uEGSXhP/Stc3Grb1i47/0/bi8786Nj685+3+V6Qjeu9IxJH0NdeHIrlpMJLH7o3kz3dH27pt0bb7zmj79e3pQ/dFrn9L5H78
        +ci9dHPkN3868t/aHPnfbYr2j1yTDkMx2n+5IR3x375H3NveIe5J8r//zP6buH/23eP+q2okB94x7mN79u2+IO53pQ3lt2KaHD8X
        9zVjoxd0+v+OevVc1O+4KOqfGdtzYLxpiNqyRC491lJ8h0eGzj5E5fyAn22/IJDpAJzrY7YhkKvPtq09/12a2DXn99sb2jsa2lc2
        tHc1tK9qaO9uaP9AQ/uahvYPNbSnOx98a7/hR5E/574oxB1pgO9LA/xk+sJPpQG+OQ3w43dH8pc0wFekAd5ze7Q9lwY4SQP8pTTA
        h26O3N/SAF+fBvjRTZGfSwNcSAO8c0O0P5O9g/X7yuNZeApPjh3YG6vv+c0dQ/t3fGrTtTdcu+m6T2bPfCD7v9j+yrOj5aHsfSxW
        alPdC4XZuOpYT+RvHa7Gj3qnm2pm34sDrfUZzF7Aw8nDycttL7fdlb8rf7j9cPtLK15acabjTEd9ZX3l0c6jnWNdY13/TJcbVt2w
        alu6ZNvseDxdXuh8oTM7L03Ryuy6I+1H2u/J35PP+sv6TYMaj7756JuXvXHZG0+ffvr0/afuP7Wuvq6eLCaLHa93vH79yetPPnHi
        iRMfTpfnX3v+tV+kS7bNjh9Pl80nN5/MzovFWMyuu+/UfaeeOv3U6ay/rN8zafHz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz
        8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz87/f/dkEo5XaZG6irxSdB+ciWfXH+Sj2F5tr
        oOUmP6wKHz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/
        Pz8/Pz8/Pz8///L7I2KxUpvqXijMxsbtPZG/YrgaP+ydbqqZlpv7cFD2+Pn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5
        +fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5l98fEfVKbTI30VeKzsNzkbR9fz429heba6DlJj+s
        Ch8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8//6X3R8SJSm2qe6Ew
        GxuP9QxX43u9000103ITHwwKHj8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/
        Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8///L7I6JeqU3mJvpK0Tk3F0lyfD6u6i8210DLTX5YFT5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+
        fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fv7l90fEYqU21b1QmI3i9p7If3RD
        Nb7TO91UMy039+Gg7PHz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz
        X3p/RNQrtcncRF8pOv8+F8mq0nz09heba6DlJj+oCh8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/
        Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/P//y+yNisVKb6l4ozEbxWE/kP7ehGt/unW6qmZab+3BQ9vj5+fn5+fn5
        +fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+ZffHxH1
        Sm0yN9FXiq6OuUjWjszHhv5icw203OSHVeHj5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn57/0/ohYrNSmuhcKs1Ha3hP54Q3VeKx3uqlmWm7ug0HZ4+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fnX35/RNQrtcncRF8puopzkaw7Mh8f6y8210DL
        TX5YFT5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+
        fn5+fn5+fv7l90fEYqU21b1QmI3SsZ7IHzxUjYO9000103JzHw7KHj8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/
        Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz//pfdHRL1Sm8xN9JWi67a5SDYen48r+4vNNdBykx9UhY+fn5+fn5+fn5+fn5+fn5+f
        n5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn3/5/RGxWKlNdS8UZuPq
        7T2R/9mhajzSO91UMy039+Gg7PHz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz
        8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8y+/PyLqldpkbqKvFF0PzEVyXWk+1vcXm2ug5SY/rAofPz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/
        Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/P/+l90fEiUptqnuhMBtXH+uJ/B8O/eDGprrpHz9/prU+zwoe
        Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/
        Pz//8vsjol6pTeYm+krRdXAukhtH5mP95cXmGtj3Yot9qsLHz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/P
        z8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8+//P6IWKzUproXCrNxzfaeyJ88VI3Jx6ebaqbl5j4clD1+fn5+
        fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fv7l
        90dEvVKbzE30laLr8FwkW2rzceXlxeYaaLnJD6vCx8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/P
        z8/Pz8/Pz8/Pz8/Pz//+8f8b
        """

    private static let longerAudio = """
        7dxvbF1lHQfw3+m9XdduNROXWENHhiu7F6KExSEC/sFh6kggWQUEEttZe+/oQrvh2o1ImnhTKrsJEF+Y+Ce2sXHGjSDGtyKJvEAb
        Ml5oYoImmtVg4hIj0oSN3k2Y57Qd3O0KamIzcvP5nXt6znl2znM/53m+dy+fiNi4Z/xrD351fPPmiJZYPq7ZObp//6GIGBk9NFyK
        Cyp3MqL9+Ugi+7xdyYV3XXx9S7xr5dLv/sf4gcEH0vMvjT+w9J25xt7aftPw5H/xvUn259Wly55yaXwsPXaXR8bG335ipd+lZ1vu
        Hy3tHUxPNo+WLn73Yrrviq+fW7r46HBp5EB2Mjo8cuDQ3lK5/s71X0wb9u8c3FcaKac3tVw2unffnrR946HRpU7rmR8531Ep7ejg
        gZHN9R2t+9zg+OBb/URPabmf7tKB8p66V16/8lw2LT8eG//KSHqeHsdKdfd8e/DQ0Lb6YertvWNXNunZng7Sq7EzPd35DgPbWF3n
        soG4Lu311mTHc+vO/Tm67k+Pf0g+ezbZkM1f9ie5ZWHHjypJtA4ff+R4Jtzw4ODYgyv9Z3vX2PjSlJz/zo0R+ey8O9UP1bXX76X0
        3x6uk6TPxD/T/Y26Y+2i6/90vPj+L4+ND+1/u/816YjeMxxxLJ3m2mAkNw1E8tg9kfzxrmjZtCta9t0RLb+8LX3p3sj17YjcDz8T
        uZdvjvz2T0T+G9sj/+tt0frBa9JhKETrz7ekI/6rd4l7y/Ih/ZnVBTv5339m7xD3lX6X4/6pd477LyqR/O65fxf3sf0H910Q9zvT
        htJbMU1OrsR9w9joBZ3+v6NeWYn67RdF/ZNj+x8abxiiliyRS6+1FN+h4cHllyifH/Dl9gsCmQ7ASh+zdYFcv9y28Xz/aWI3nD9v
        rWtvq2tfW9feUde+rq69s679fXXtG+ra31/Xnp6MnPdtrPtR5FfcF4W4LQ3wvWmAn0wn/Ewa4JvTAD9+VyR/SgN8RRrg/bdFy3Np
        gJM0wF9IA3zk5sj9JQ3w9WmAH90W+bk0wF1pgPduidZnsjnYfLA0noWn68mxhw7E+rufv33w0J6Pb7v2hmu3Xfex7J0fyv5fbNvz
        7GhpMJuPxXJ1qnOhazauOtEd+VuHKvGDnumGmjn4Un9zfQayCXg4eTh5peWVljvzd+aPth5tfXnNy2vOtZ1rq62trT3efrx9rGOs
        4+/pdsO6G9btSrfsmF2Pp9uL7S+2Z/elKVqbPXes9Vjr3fm781l/Wb9pUOPRNx9987I3Lnvj6bNPn73vzH1nNtU21ZLFZLHt9bbX
        rz99/eknTj1x6gPp9sJrL7z2s3TLjtn14+m2/fT209l9sRiL2XP3nrn3zFNnnzqb9Zf1ey4tfn5+fn5+fn5+fn5+fn5+fn5+fn5+
        fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn7+97o/W2C0XJ3MTfQWo/3wXCTr
        fj8fhb5CY/U33eKHFeHj5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+dffX9ELJarU50LXbOxdXd35K8YqsT3e6Ybaqbp1j4ckD1+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+
        fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fv7V90dErVydzE30FqP96FwkLd+dj619
        hcbqb7rFDyvCx8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz89/6f0R
        capcnepc6JqNrSe6hyrxnZ7phpppuoUPBgSPn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+f
        n5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn59/9f0RUStXJ3MTvcVon5uLJDk5H1f1FRqrv+kWP6wIHz8/Pz8/Pz8/Pz8/Pz8/
        Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8//+r7I2KxXJ3qXOia
        jcLu7sh/aEslvtUz3VAzTbf24YDs8fPz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz
        8/Pz8/Pz8/Nfen9E1MrVydxEbzHa/zoXybrifPT0FRqrv+kWP6gIHz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/
        Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8//+r7I2KxXJ3qXOiajcKJ7sh/ekslvtkz3VAzTbf24YDs
        8fPz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz
        8/Pzr74/Imrl6mRuorcYHW1zkWwcno8tfYXG6m+6xQ8rwsfPz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/P
        z8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pf+n9EbFYrk51LnTNRnF3d+SHtlTisZ7phpppurUPBmSPn5+fn5+fn5+fn5+fn5+fn5+fn5+f
        n5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn59/9f0RUStXJ3MTvcXoKMxFsunY
        fHy4r9BY/U23+GFF+Pj5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5
        +fn5+fn5+fn5+fn5+fn5+VffHxGL5epU50LXbBRPdEf+8JFKHO6ZbqiZplv7cED2+Pn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5
        +fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fkvvT8iauXqZG6itxgdn5+LZOvJ+biyr9BY/U23+EFF+Pj5+fn5+fn5
        +fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+VffHxGL
        5epU50LXbFy9uzvyPzlSiUd6phtqpunWPhyQPX5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+
        fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+/tX3R0StXJ3MTfQWo+P+uUiuK87H5r5CY/U33eKHFeHj5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn57/0/og4Va5OdS50zcbVJ7oj/9sj37uxoW76
        20+faa7Ps4LHz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/P
        z8/Pz8/Pz8/Pz8+/+v6IqJWrk7mJ3mJ0HJ6L5Mbh+dh8eaGx+g++1GSfivDx8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz
        8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Ovvj8iFsvVqc6Frtm4Znd35E8fqcTk49MNNdN0
        ax8OyB4/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/Pz8/
        Pz8/Pz8/P//q+yOiVq5O5iZ6i9FxdC6SHdX5uPLyQmP1N93ihxXh4+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn
        5+fn5+fn5+fn5+fn5+fn5+fn53/v+/8F
        """
}
#endif
