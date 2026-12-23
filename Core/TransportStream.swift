import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

enum TransportStream {
    private static let packetSize = 188

    /// Check every complete packet supplied, whether a full segment or a 4 KiB probe ending mid-packet.
    static func valid(_ bytes: Data) -> Bool {
        let packets = bytes.count / packetSize
        guard packets >= 3 else { return false }
        var hasPayload = false
        for packet in 0..<packets {
            let offset = bytes.startIndex + packet * packetSize
            let flags = bytes[offset + 3]
            guard bytes[offset] == 0x47, bytes[offset + 1] & 0x80 == 0, flags & 0xc0 == 0 else { return false }
            switch flags & 0x30 {
            case 0x10: break // Payload only.
            case 0x20: guard bytes[offset + 4] == 183 else { return false }
            case 0x30: guard bytes[offset + 4] <= 182 else { return false }
            default: return false
            }
            let nullPacket = bytes[offset + 1] & 0x1f == 0x1f && bytes[offset + 2] == 0xff
            if flags & 0x10 != 0 && !nullPacket { hasPayload = true }
        }
        return hasPayload
    }

    /// A false result leaves the original .ts available for Files. Only publish a verified MP4.
    static func export(_ source: URL, to mp4: URL) async throws -> Bool {
        try Task.checkCancellation()
        #if canImport(AVFoundation)
        let files = FileManager.default
        guard source.isFileURL, mp4.isFileURL, !files.fileExists(atPath: mp4.path) else { return false }
        let staging = mp4.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? files.removeItem(at: staging) }
        do {
            let complete = try await remux(source, to: staging)
            try Task.checkCancellation()
            guard complete else { return false }
            try files.moveItem(at: staging, to: mp4)
            return true
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return false
        }
        #else
        return false
        #endif
    }

    #if canImport(AVFoundation)
    private static func remux(_ source: URL, to staging: URL) async throws -> Bool {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard let sample = try input.read(upToCount: 4096), valid(sample),
              try input.seekToEnd() % UInt64(packetSize) == 0 else { return false }
        let asset = AVURLAsset(url: source)
        guard let original = try await inspect(asset),
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              session.supportedFileTypes.contains(.mp4) else { return false }
        try Task.checkCancellation()
        if #available(iOS 18, macOS 15, *) {
            try await session.export(to: staging, as: .mp4)
        } else {
            session.outputURL = staging
            session.outputFileType = .mp4
            let cancellation = LegacyCancellation(session: session)
            await withTaskCancellationHandler {
                await session.export()
            } onCancel: {
                cancellation.request()
            }
            try Task.checkCancellation()
            guard session.status == .completed else { return false }
        }
        let result = AVURLAsset(url: staging)
        guard let output = try await inspect(result), try await result.load(.isPlayable),
              output.audioCount == original.audioCount,
              abs(output.seconds - original.seconds) <= min(0.25, original.seconds * 0.02)
        else { return false }
        return true
    }

    private static func inspect(_ asset: AVAsset) async throws -> (seconds: Double, audioCount: Int)? {
        let seconds = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video)
        guard seconds.isFinite, seconds > 0, !video.isEmpty else { return nil }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        return (seconds, audio.count)
    }

    // Only the iOS 17 / macOS 13–14 cancellation request crosses task boundaries.
    private struct LegacyCancellation: @unchecked Sendable {
        let session: AVAssetExportSession
        func request() { session.cancelExport() }
    }
    #endif
}
