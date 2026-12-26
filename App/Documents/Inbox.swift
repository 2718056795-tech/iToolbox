#if STANDALONE
    import Foundation
    extension Repository {
        func receive() throws {
            guard let id = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String,
                let group = DocumentDisk.fm.containerURL(forSecurityApplicationGroupIdentifier: id)
            else { return }
            let folders = try DocumentDisk.fm.contentsOfDirectory(at: group, includingPropertiesForKeys: nil)
            for f in folders where f.lastPathComponent.hasPrefix("Inbox-") {
                let files = try DocumentDisk.fm.contentsOfDirectory(at: f, includingPropertiesForKeys: nil).sorted {
                    $0.path < $1.path
                }
                _ = try publish(files, name: nil, operation: DocumentTool.store.rawValue)
                try DocumentDisk.fm.removeItem(at: f)
            }
        }
    }
#endif
