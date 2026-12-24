import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

struct MediaPicker: UIViewControllerRepresentable {
    let mode: MediaJob
    var maximum: Int = 0
    let onSelection: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = mode.isLive ? .livePhotos : (mode.inputType == .movie ? .videos : .images)
        configuration.selectionLimit = mode.multi ? maximum : 1
        if mode.multi { configuration.selection = .ordered }
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onSelection) }

    final class Coordinator: PHPickerViewControllerDelegate {
        let didChoose: ([PHPickerResult]) -> Void
        init(_ onSelection: @escaping ([PHPickerResult]) -> Void) { didChoose = onSelection }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            didChoose(results)
        }
    }
}

enum MediaSources {
    static func documents(_ items: [ImportItem], in folder: URL) async throws -> [URL] {
        var paths = [URL]()
        for item in items {
            do { paths.append(try await item.copy(into: folder).url) }
            catch { throw MediaFailure(item.describe(error)) }
        }
        return paths
    }

    static func photos(_ results: [PHPickerResult], job: MediaJob, in folder: URL,
                       startingAt: Int = 0) async throws -> [URL] {
        var files = [URL]()
        for result in results {
            try Task.checkCancellation()
            let provider = result.itemProvider
            let path = folder.appendingPathComponent(String(startingAt + files.count))
            let url: URL
            if job.isLive {
                url = try await pairedMovie(of: provider, at: path)
            } else {
                guard let type = provider.registeredTypeIdentifiers.compactMap({ UTType($0) })
                    .first(where: { $0.conforms(to: job.inputType) }) else {
                    throw MediaFailure("无法读取所选媒体的文件类型。")
                }
                // A cancelled iCloud request need not call its completion handler.
                let (stream, continuation) = AsyncThrowingStream<URL, Error>.makeStream()
                let progress = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { source, error in
                    do {
                        if let error { throw error }
                        guard let source else { throw MediaFailure("未能载入原件，请检查 iCloud 下载状态。") }
                        // The picker removes the source on return from this callback.
                        let ext = source.pathExtension.isEmpty ? type.preferredFilenameExtension ?? "dat" : source.pathExtension
                        let target = path.appendingPathExtension(ext)
                        try FileManager.default.copyItem(at: source, to: target)
                        if case .terminated = continuation.yield(target) {
                            try? FileManager.default.removeItem(at: target)
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { reason in
                    if case .cancelled = reason { progress.cancel() }
                }
                var iterator = stream.makeAsyncIterator()
                guard let copy = try await iterator.next() else { throw CancellationError() }
                url = copy
            }
            guard !Task.isCancelled else {
                try? FileManager.default.removeItem(at: url)
                throw CancellationError()
            }
            files.append(url)
        }
        return files
    }

    private static func pairedMovie(of provider: NSItemProvider, at path: URL) async throws -> URL {
        let live: PHLivePhoto = try await withCheckedThrowingContinuation { continuation in
            provider.loadObject(ofClass: PHLivePhoto.self) { item, error in
                if let live = item as? PHLivePhoto {
                    continuation.resume(returning: live)
                } else {
                    continuation.resume(throwing: error ?? MediaFailure("所选项目无法作为实况照片载入。"))
                }
            }
        }
        try Task.checkCancellation()
        guard let resource = PHAssetResource.assetResources(for: live).first(where: {
            $0.type == .pairedVideo || $0.type == .fullSizePairedVideo
        }) else { throw MediaFailure("该实况照片缺少配对视频，请先在相册中下载完整原件。") }
        let url = path.appendingPathExtension("mov")
        return try await withCheckedThrowingContinuation { continuation in
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: nil) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: url) }
            }
        }
    }
}
