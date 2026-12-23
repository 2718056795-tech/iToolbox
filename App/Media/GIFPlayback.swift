import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct GIFPlayback: View {
    let url: URL

    var body: some View {
        GIFPlayer(url: url).id(url)
    }
}

private struct GIFPlayer: View {
    let url: URL
    @Environment(\.scenePhase) private var phase
    @Environment(\.dashboardMotionEnabled) private var automaticMotion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var manualPlay: Bool?
    @State private var frame: GIFReader.Frame?
    @State private var failed = false

    private enum Mode { case inactive, paused, playing }

    private var mode: Mode {
        guard phase == .active else { return .inactive }
        return (manualPlay ?? (automaticMotion && !reduceMotion)) ? .playing : .paused
    }

    var body: some View {
        Color.toolboxWell
            .frame(height: 200)
            .overlay {
                if failed {
                    Label("无法预览 GIF，可保存到“文件”后查看。", systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(.secondary).padding()
                        .accessibilityIdentifier("gif-playback-error")
                } else if let frame {
                    Image(frame.image, scale: 1, label: Text("GIF 预览"))
                        .resizable().scaledToFit().privacySensitive()
                        .accessibilityIdentifier("gif-playback")
                } else {
                    ProgressView("正在读取 GIF")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if let frame, frame.count > 1 {
                    Button { manualPlay = mode != .playing } label: {
                        Image(systemName: mode == .playing ? "pause.fill" : "play.fill")
                            .font(.headline).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.6), in: Circle())
                    }
                    .buttonStyle(.plain).padding(8)
                    .accessibilityLabel(mode == .playing ? "暂停 GIF 预览" : "播放 GIF 预览")
                    .accessibilityIdentifier("gif-playback-toggle")
                }
            }
            .onChange(of: reduceMotion) { _, enabled in
                if enabled { manualPlay = false }
            }
            .task(id: mode) { await play(mode) }
            .onDisappear { frame = nil }
    }

    @MainActor
    private func play(_ mode: Mode) async {
        guard mode != .inactive else { return }
        if mode == .paused, frame != nil { return }
        let reader = GIFReader(url: url)
        failed = false
        do {
            if frame == nil {
                let first = try await reader.read(0)
                try Task.checkCancellation()
                frame = first
            }
            guard mode == .playing, var current = frame, current.count > 1 else { return }
            let clock = ContinuousClock()
            var deadline = clock.now
            while true {
                // Decode one frame ahead. Absolute deadlines keep decoding time
                // from accumulating as drift, including across loop boundaries.
                deadline += current.delay
                let next = try await reader.read((current.index + 1) % current.count)
                try await clock.sleep(until: deadline, tolerance: .milliseconds(2))
                try Task.checkCancellation()
                frame = next
                current = next
                if clock.now - deadline > .milliseconds(100) { deadline = clock.now }
            }
        } catch {
            guard !Task.isCancelled else { return }
            frame = nil
            failed = true
        }
    }
}

/// Decodes the app's own bounded GIF exports off the main actor. The view task
/// owns this reader, so pausing or leaving the page releases the image source.
private actor GIFReader {
    struct Frame {
        let image: CGImage
        let index: Int
        let count: Int
        let delay: Duration
    }

    private let url: URL
    private var source: CGImageSource?

    init(url: URL) { self.url = url }

    func read(_ index: Int) throws -> Frame {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            if source == nil {
                source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            }
            guard let source, let type = CGImageSourceGetType(source), type as String == UTType.gif.identifier else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let count = CGImageSourceGetCount(source)
            guard (1...180).contains(count), (0..<count).contains(index),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let gif = info[kCGImagePropertyGIFDictionary] as? [CFString: Any],
                  let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] ?? gif[kCGImagePropertyGIFDelayTime]) as? NSNumber,
                  delay.doubleValue.isFinite, delay.doubleValue > 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // Materialize the pixels here, then drop ImageIO's cached reference.
            let options = [kCGImageSourceShouldCache: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            guard let image = CGImageSourceCreateImageAtIndex(source, index, options) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            CGImageSourceRemoveCacheAtIndex(source, index)
            return Frame(image: image, index: index, count: count, delay: .seconds(delay.doubleValue))
        }
    }
}
