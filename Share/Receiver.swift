import UIKit
import UniformTypeIdentifiers

final class Receiver: UIViewController {
    private let status = UILabel()
    private let save = UIButton(type: .system)
    private let close = UIButton(type: .system)
    private var zh: Bool { Locale.preferredLanguages.first?.hasPrefix("zh") == true }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.text = zh ? "存储图片、PDF 或 ZIP 的副本。打开 iToolbox 的「本地副本」接收并核对。"
            : "Save copies of images, PDFs or ZIPs. Open Local Copies in iToolbox to receive and review them."
        status.numberOfLines = 0
        status.textAlignment = .center
        save.configuration = .filled()
        save.setTitle(zh ? "存储副本" : "Save copies", for: .normal)
        close.setTitle(zh ? "取消" : "Cancel", for: .normal)
        save.addTarget(self, action: #selector(receive), for: .touchUpInside)
        close.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [status, save, close])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.8),
        ])
    }
    @objc private func cancel() { extensionContext?.cancelRequest(withError: CancellationError()) }
    @objc private func receive() {
        guard let context = extensionContext else { return }
        let items = (context.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        save.isEnabled = false
        close.isEnabled = false
        Task {
            do {
                let fm = FileManager.default
                guard let group = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String,
                    let shared = fm.containerURL(forSecurityApplicationGroupIdentifier: group),
                    (1...50).contains(items.count)
                else { throw CocoaError(.fileReadNoPermission) }
                let folder = shared.appending(path: ".stage-" + UUID().uuidString)
                try fm.createDirectory(
                    at: folder, withIntermediateDirectories: false,
                    attributes: [.protectionKey: FileProtectionType.complete])
                defer { try? fm.removeItem(at: folder) }
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var protected = folder
                try protected.setResourceValues(values)
                for (i, p) in items.enumerated() {
                    // A provider can also advertise a thumbnail or an abstract
                    // public.image before the actual file representation.
                    let types = p.registeredTypeIdentifiers.compactMap { UTType($0) }
                    guard let type = types.first(where: { $0 == .pdf || $0 == .zip })
                        ?? types.first(where: { $0.conforms(to: .image) && $0.preferredFilenameExtension != nil }),
                        let ext = type.preferredFilenameExtension, !ext.isEmpty, !ext.contains("/")
                    else { throw CocoaError(.fileReadUnsupportedScheme) }
                    let destination = folder.appending(path: String(format: "Shared-%03d.", i + 1) + ext)
                    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                        p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                            do {
                                if let error { throw error }
                                guard let url else { throw CocoaError(.fileReadCorruptFile) }
                                let size = try Self.size(of: url)
                                try FileManager.default.copyItem(at: url, to: destination)
                                guard try Self.size(of: destination) == size else { throw CocoaError(.fileReadCorruptFile) }
                                try FileManager.default.setAttributes(
                                    [.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
                                c.resume()
                            } catch { c.resume(throwing: error) }
                        }
                    }
                }
                try fm.moveItem(at: folder, to: shared.appending(path: "Inbox-" + UUID().uuidString))
                context.completeRequest(returningItems: nil)
            } catch {
                status.text = zh ? "本批未存储。请确认没有空文件，检查格式、可用空间与共享权限后重试。"
                    : "No copies saved. Check for empty files, unsupported formats, low storage or missing App Group access and retry."
                save.isEnabled = true
                close.isEnabled = true
            }
        }
    }

    private nonisolated static func size(of url: URL) throws -> Int {
        guard url.isFileURL else { throw CocoaError(.fileReadCorruptFile) }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return size
    }
}
