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
        return images + "\n" + movies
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
        let clip = try fixture(Self.movie, "tone.mov")
        let original = try Data(contentsOf: clip)
        let silent = try fixture(Self.silent, "silent.mov")
        let audioTail = try fixture(Self.longerAudio, "tail.mov")
        let paired = try await one(.liveMovie, clip)
        try check(paired.url.pathExtension == "mov" && Data(contentsOf: paired.url) == original, "实况 MOV 内容变化")
        let dimensions = try await verifyMovie(paired.url)
        let animation = try await one(.liveGIF, audioTail)
        let count = try verifyGIF(animation.url)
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

    private func pixel(_ image: CGImage, corner: Bool = false) throws -> (red: Bool, blue: Bool, white: Bool, alpha: UInt8) {
        let x = corner ? 2 : image.width / 2
        let y = corner ? 2 : image.height / 2
        guard let point = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let canvas = bitmap(width: 1, height: 1), let raw = canvas.data else { throw MediaFailure("无法读取像素") }
        defer { withExtendedLifetime(canvas) {} }
        canvas.setBlendMode(.copy)
        canvas.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let rgb = raw.assumingMemoryBound(to: UInt8.self)
        return (rgb[0] > 170 && rgb[2] < 80, rgb[2] > 170 && rgb[0] < 80,
                min(rgb[0], rgb[1], rgb[2]) > 230, rgb[3])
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

    private func verifyGIF(_ url: URL) throws -> Int {
        guard let gif = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(gif),
              type as String == UTType.gif.identifier else { throw MediaFailure("无法解码 GIF") }
        let count = CGImageSourceGetCount(gif)
        try check(count == 20, "两秒画面转 GIF 得到 \(count) 帧")
        var seconds = 0.0
        for index in 0..<count {
            guard let frame = CGImageSourceCreateImageAtIndex(gif, index, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(gif, index, nil) as? [String: Any],
                  let properties = info[kCGImagePropertyGIFDictionary as String] as? [String: Any],
                  let delay = properties[kCGImagePropertyGIFDelayTime as String] as? NSNumber else {
                throw MediaFailure("GIF 缺帧或时间信息")
            }
            seconds += delay.doubleValue
            if index == 0 { try check(pixel(frame).red, "GIF 首帧错误") }
            if index == count - 1 { try check(pixel(frame).blue, "GIF 末帧错误") }
        }
        try check(abs(seconds - 2) < 0.03, "GIF 长度与画面不符")
        return count
    }

    // Synthetic inputs only, packed with raw DEFLATE to keep the Swift fixture small.
    // HEIC is a 128×96 red HEVC Main frame. Each MOV contains the same 20-frame H.264
    // red-to-blue gradient, with either no audio or a 48 kHz, 1 kHz stereo PCM tone.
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

    private static let silent = """
        5ZfNaxNBFMDfJpWqiVAwQqRRVpsmqWhJVFriQWoqMQeFetCDWmWb2TShu03MblIVwdAKCSh4EPxARSHiB4h/gPTgQeyhFz2pp64n
        C17ag6KoxPe2SbNJpN4zw8zOx7558/b95u3sAoAroV/MnNdFEcAGK7V9UE2n8wCgqPkkg4ZkXwTofAcCUK4noVGquT8EayYb5rKe
        lSawfUafMNe0t2rDdWHtdf61rkCXJbPrlZmuYe2RFU2vz6jqNefaulWWkrAhqqz52QNYRuBKxezsSTIlSw01qWTzKSZbJZ0ncSAd
        kyaZIqOQ8FZNTSZw3JVXTaVWM3fXFDFUlMsqolWR47CkS6t6wMtW9HhYVk5YHtlZnUdYTmn6mILtJ5quMYvMLSkfD1ndFI0eGzF9
        jwWdtAQxbMZqEluOovxAqD8U7g8FQ6KSGruwd2C/xTR3hRwRRKlhIfLaUfkM7nGsPwmHfgldxI8uwtBy5HFBgHXJ+Zl5srArI2mZ
        qgVU3JpuIqlZ5QLooLYHrY9bxqv3zJrhvUsWS2j8N5Y/lvpnU/9/dbO8S9Pj6fr69tO0JXJMp63hfq5NZcF54g26KIEuGkQP7cPx
        9VPmNtg8qzKJttcPuXR107L7EfQueKBjOF6Ah977LelB7sNoe+Wz5E+5NG2/HA3AhuIcCI6PBviP+1vTaNs9fMEK3ncOwW9H8Pc4
        BP8UwdvuGODjB/y3VfALHqR+m0Pqc0hdWDSgl8Nw91O4b+0pwE0OwX+h93zAAC+P4OmAP4jgb/AHfmMngnclDejhEHyAIj6O4K9x
        CN6P4Lc9M2Anj+Ap4ovlAhQ5BH8EwfvwjN/BIfg+ivgXCH6GQ/DjCD6IZ7zI4Sd9H0X8+/LdcEs68PXlq/bKsw3U6Q8+jAe82M1f
        uO+icP+O4T59nb9wpz/4SAnf85yA/ws=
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
