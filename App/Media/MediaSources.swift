import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

struct MediaPicker: UIViewControllerRepresentable {
    let mode: MediaJob
    let onSelection: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = mode.isLive ? .livePhotos : (mode.inputType == .movie ? .videos : .images)
        configuration.selectionLimit = mode.multi ? 0 : 1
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
    static func documents(_ urls: [URL], in folder: URL) async throws -> [URL] {
        try urls.enumerated().map { index, source in
            try Task.checkCancellation()
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let target = folder.appendingPathComponent(String(index)).appendingPathExtension(source.pathExtension)
            var failure: NSError?
            var copyFailure: Error?
            NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &failure) { local in
                do {
                    guard try local.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                        throw MediaFailure("请选择普通文件。")
                    }
                    try FileManager.default.copyItem(at: local, to: target)
                } catch { copyFailure = error }
            }
            if let failure { throw failure }
            if let copyFailure { throw copyFailure }
            return target
        }
    }

    static func photos(_ results: [PHPickerResult], job: MediaJob, in folder: URL) async throws -> [URL] {
        var files = [URL]()
        for result in results {
            try Task.checkCancellation()
            let provider = result.itemProvider
            let path = folder.appendingPathComponent(String(files.count))
            if job.isLive {
                files.append(try await pairedMovie(of: provider, at: path))
            } else {
                guard let type = provider.registeredTypeIdentifiers.compactMap({ UTType($0) })
                    .first(where: { $0.conforms(to: job.inputType) }) else {
                    throw MediaFailure("无法读取所选媒体的文件类型。")
                }
                let url: URL = try await withCheckedThrowingContinuation { continuation in
                    // The picker removes its temporary URL on return from this callback.
                    provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { source, error in
                        do {
                            if let error { throw error }
                            guard let source else { throw MediaFailure("未能载入原件，请检查 iCloud 下载状态。") }
                            let ext = source.pathExtension.isEmpty ? type.preferredFilenameExtension ?? "dat" : source.pathExtension
                            let target = path.appendingPathExtension(ext)
                            try FileManager.default.copyItem(at: source, to: target)
                            continuation.resume(returning: target)
                        } catch { continuation.resume(throwing: error) }
                    }
                }
                files.append(url)
            }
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
