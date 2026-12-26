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
        status.text = zh ? "存入 iToolbox，打开应用后处理" : "Save to iToolbox for processing in the app"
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
                defer { try? fm.removeItem(at: folder) }
                try fm.createDirectory(
                    at: folder, withIntermediateDirectories: false,
                    attributes: [.protectionKey: FileProtectionType.complete])
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var protected = folder
                try protected.setResourceValues(values)
                for (i, p) in items.enumerated() {
                    guard
                        let type = p.registeredTypeIdentifiers.compactMap({ UTType($0) }).first(where: {
                            $0.conforms(to: .image) || $0 == .pdf || $0 == .zip
                        }),
                        let ext = type.preferredFilenameExtension
                    else { throw CocoaError(.fileReadUnsupportedScheme) }
                    let destination = folder.appending(path: String(format: "Shared-%03d.", i + 1) + ext)
                    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                        p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                            do {
                                guard let url,
                                    try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                                else { throw CocoaError(.fileReadCorruptFile) }
                                try FileManager.default.copyItem(at: url, to: destination)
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
                status.text = zh ? "请检查文件格式、可用空间与共享权限。" : "Check format, space and App Group access."
                save.isEnabled = true
                close.isEnabled = true
            }
        }
    }
}
