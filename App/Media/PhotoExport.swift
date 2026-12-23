import SwiftUI
import Photos

@MainActor
enum PhotoExport {
    static func requestAccess() async throws {
        guard PermissionPurpose.has("NSPhotoLibraryAddUsageDescription", or: "NSPhotoLibraryUsageDescription") else {
            throw MediaFailure("当前应用或容器缺少相册权限说明，请点分享按钮存储到“文件”。")
        }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            throw MediaFailure("未获相册添加权限。可在系统设置中允许，或点分享按钮存储到“文件”。")
        }
        try Task.checkCancellation()
    }

    static func save(_ files: [MediaFile], as type: PHAssetResourceType) async throws {
        try Task.checkCancellation()
        guard !files.isEmpty else { throw MediaFailure("没有可保存的文件。") }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for file in files {
                    PHAssetCreationRequest.forAsset().addResource(with: type, fileURL: file.url, options: nil)
                }
            }
        } catch {
            throw MediaFailure("未能存入相册。\(error.localizedDescription) 也可点分享按钮存到“文件”。")
        }
    }
}

/// The conversion folder is temporary. Keep it alive until PhotoKit confirms
/// the transaction, even if the user closes the export sheet during the save.
struct SaveImagesButton: View {
    let files: [MediaFile]
    let folder: MediaFolder
    @State private var saving = false
    @State private var saved = false
    @State private var errorMessage: String?

    var body: some View {
        if saved {
            MediaSuccessLabel("已保存 \(files.count) 张图片到相册")
                .accessibilityIdentifier("images-saved")
        } else {
            Button {
                guard !saving, !files.isEmpty else { return }
                saving = true
                errorMessage = nil
                Task { @MainActor [files, folder] in
                    defer {
                        withExtendedLifetime(folder) {}
                        saving = false
                    }
                    do {
                        try await PhotoExport.requestAccess()
                        try await PhotoExport.save(files, as: .photo)
                        saved = true
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            } label: {
                HStack {
                    if saving {
                        ProgressView()
                        Text("正在保存…")
                    } else {
                        Label("保存到相册", systemImage: "square.and.arrow.down")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(saving || files.isEmpty)
            .accessibilityIdentifier("images-save")
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("images-save-error")
            }
        }
    }
}
