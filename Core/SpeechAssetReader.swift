#if canImport(AVFoundation)
import AVFoundation
import AudioToolbox
import CoreMedia
import Foundation

/// Read a single part on the original asset timeline, without AVAudioFile,
/// an intermediate export, or a second lossy encode.
enum SpeechAssetReader {
    private static let rate = SpeechInput.whisperRate
    enum Failure: Error { case range, noAudio, reader, format, incomplete }

    static func whisperAudio(_ asset: AVAsset, part: SpeechBatch.Part) async throws -> AVAudioPCMBuffer {
        try Task.checkCancellation()
        let end = part.start + part.duration
        guard part.start.isFinite, part.start >= 0, part.duration.isFinite,
              part.duration > 0, part.duration <= 45, end > part.start,
              (asset as? AVURLAsset)?.url.isFileURL != false else { throw Failure.range }
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw Failure.noAudio }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, part.start < duration, end <= duration + 0.001 else { throw Failure.range }

        // Keep both channels until the final fold-down. A decoder selecting
        // just channel zero would silently discard right-only speech.
        var channels = 1
        for track in tracks {
            try Task.checkCancellation()
            let descriptions = try await track.load(.formatDescriptions)
            if descriptions.isEmpty || descriptions.contains(where: {
                CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame != 1
            }) {
                channels = 2
                break
            }
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        output.alwaysCopiesSampleData = false
        let reader = try AVAssetReader(asset: asset)
        guard reader.canAdd(output) else { throw Failure.reader }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: part.start, preferredTimescale: 600_000),
                                       end: CMTime(seconds: end, preferredTimescale: 600_000))
        try Task.checkCancellation()
        guard reader.startReading() else { throw reader.error ?? Failure.reader }
        // Only cancelReading crosses threads. All sample access stays on the
        // calling task, including cleanup on a malformed or truncated buffer.
        let cancellation = Cancellation(reader: reader)
        return try await withTaskCancellationHandler {
            defer { if reader.status == .reading { reader.cancelReading() } }
            var clip = try Clip(part)
            while true {
                try Task.checkCancellation()
                let more = try autoreleasepool {
                    guard let sample = output.copyNextSampleBuffer() else { return false }
                    try clip.append(sample)
                    return true
                }
                if !more { break }
            }
            try Task.checkCancellation()
            guard reader.status == .completed else { throw reader.error ?? Failure.reader }
            return try clip.finish()
        } onCancel: {
            cancellation.reader.cancelReading()
        }
    }

    private struct Cancellation: @unchecked Sendable {
        let reader: AVAssetReader
    }

    private struct Clip {
        let buffer: AVAudioPCMBuffer
        let limit: Int
        let tolerance: Int
        var origin: Double
        var length = 0
        var copied = 0
        var first = true
        var scratch = [Float](repeating: 0, count: 4096 * 2)

        init(_ part: SpeechBatch.Part) throws {
            origin = part.start
            limit = Int((part.duration * rate).rounded())
            tolerance = min(Int(rate / 10), max(1, limit / 10))
            guard limit > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
                  let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(limit)) else {
                throw Failure.format
            }
            buffer = result
        }

        mutating func append(_ sample: CMSampleBuffer) throws {
            let frames = CMSampleBufferGetNumSamples(sample)
            guard frames > 0 else { return }
            let stamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard stamp.isFinite, frames <= Int(Int32.max),
                  let description = CMSampleBufferGetFormatDescription(sample),
                  let pcm = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  pcm.mFormatID == kAudioFormatLinearPCM, pcm.mSampleRate == rate,
                  pcm.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  pcm.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
                  pcm.mBitsPerChannel == 32, (1...2).contains(pcm.mChannelsPerFrame),
                  pcm.mBytesPerFrame == pcm.mChannelsPerFrame * 4,
                  let data = CMSampleBufferGetDataBuffer(sample),
                  let destination = buffer.floatChannelData?[0] else { throw Failure.format }

            // Normally PTS is absolute. Accept a zero-based mix only when its
            // first packet cannot overlap the requested start on that timeline.
            if first, abs(stamp) < 1 / rate, origin >= Double(frames) / rate { origin = 0 }
            first = false
            let offset = (stamp - origin) * rate
            guard offset < Double(limit), offset + Double(frames) > 0 else { return }
            let start = Int(offset.rounded())
            var source = max(0, length - start)
            let stop = min(frames, limit - start)
            guard source < stop else { return }
            let gap = start + source - length
            guard gap <= tolerance else { throw Failure.incomplete }
            if gap > 0 {
                destination.advanced(by: length).update(repeating: 0, count: gap)
                length += gap
            }

            let channels = Int(pcm.mChannelsPerFrame)
            let stride = Int(pcm.mBytesPerFrame)
            while source < stop {
                try Task.checkCancellation()
                let count = min(stop - source, 4096)
                let target = destination.advanced(by: length)
                try scratch.withUnsafeMutableBufferPointer { block in
                    guard let base = block.baseAddress,
                          CMBlockBufferCopyDataBytes(data, atOffset: source * stride, dataLength: count * stride,
                                                     destination: base) == noErr else { throw Failure.format }
                    for index in 0..<count {
                        let value = channels == 1 ? base[index] : (base[index * 2] + base[index * 2 + 1]) * 0.5
                        guard value.isFinite else { throw Failure.format }
                        target[index] = value
                    }
                }
                source += count
                length += count
                copied += count
            }
        }

        func finish() throws -> AVAudioPCMBuffer {
            // Padding for timestamp rounding never counts as decoded audio.
            guard copied > 0, limit - copied <= tolerance else { throw Failure.incomplete }
            buffer.frameLength = AVAudioFrameCount(length)
            return buffer
        }
    }
}
#endif
