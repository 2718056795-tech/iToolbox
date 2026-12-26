import SwiftUI
import Photos

@MainActor
enum PhotoExport {
    enum Access { case available, missing, restricted, denied }

    static var hasAddPurpose: Bool {
        PermissionPurpose.has("NSPhotoLibraryAddUsageDescription", or: "NSPhotoLibraryUsageDescription")
    }

    static let unavailableMessage = "当前应用或容器缺少相册权限说明，请点分享按钮存储到“文件”。"

    // Checking the status does not show a system alert. Request access only on Save.
    static var access: Access {
        guard hasAddPurpose else { return .missing }
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .notDetermined, .authorized, .limited: return .available
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .restricted
        }
    }

    static func requestAccess() async throws {
        guard hasAddPurpose else { throw MediaFailure(unavailableMessage) }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            throw MediaFailure("未获相册添加权限。可在系统设置中允许，或点分享按钮存储到“文件”。")
        }
        try Task.checkCancellation()
    }

    static func save(_ files: [MediaFile], as type: PHAssetResourceType) async throws {
        try Task.checkCancellation()
        guard !files.isEmpty else { throw MediaFailure("没有可保存的文件。") }
        #if DEBUG && targetEnvironment(simulator)
        if PreviewFixture.quote {
            // A successful Photos transaction alone cannot distinguish the
            // selected original from a scaled preview or the first post.
            guard type == .photo, files.count == 1,
                  let bytes = try? Data(contentsOf: files[0].url),
                  bytes == PreviewFixture.quoteOriginal else {
                throw MediaFailure("相册写入检查未匹配所选的引用原图。")
            }
        }
        #endif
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

/// Keep file export available even when Photos is restricted by the device or its host.
struct PhotoAccessHelp: View {
    let access: PhotoExport.Access
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch access {
            case .available: EmptyView()
            case .missing: Text(PhotoExport.unavailableMessage)
            case .restricted: Text("此设备限制添加照片，可通过分享存储到“文件”。")
            case .denied:
                Text("未允许添加照片。可存到“文件”，或在设置中允许当前应用或容器添加照片。")
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Button { openURL(url) } label: {
                        Label("打开设置", systemImage: "gearshape")
                            .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("photos-open-settings")
                }
            }
        }
        .font(.footnote).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The conversion folder is temporary. Keep it alive until PhotoKit confirms
/// the transaction, even if the user closes the export sheet during the save.
struct SaveImagesButton: View {
    let files: [MediaFile]
    let folder: MediaFolder
    var didSave: (() -> Void)? = nil
    @State private var saving = false
    @State private var saved = false
    @State private var errorMessage: String?
    @State private var access = PhotoExport.access
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group { controls }
            .onChange(of: phase, initial: true) { _, next in
                if next == .active { access = PhotoExport.access }
            }
    }

    @ViewBuilder private var controls: some View {
        if saved {
            MediaSuccessLabel("已保存 \(files.count) 张图片到相册")
                .accessibilityIdentifier("images-saved")
        } else if !saving, access != .available {
            PhotoAccessHelp(access: access)
        } else {
            Button {
                guard !saving, !files.isEmpty else { return }
                saving = true
                errorMessage = nil
                Task { @MainActor [files, folder] in
                    defer {
                        withExtendedLifetime(folder) {}
                        access = PhotoExport.access
                        saving = false
                    }
                    do {
                        try await PhotoExport.requestAccess()
                        try await PhotoExport.save(files, as: .photo)
                        saved = true
                        didSave?()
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
