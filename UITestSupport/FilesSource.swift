#if targetEnvironment(simulator)
import SwiftUI

/// The source app publishes bundled samples through its own coordinated
/// writes. The test runner never inserts files into a running file provider.
@main
struct FilesSource: App {
    private let readyName: String
    private static let names = ["01-Pages.pdf", "02-Scan.pdf", "03-Word.docx", "04-Windows.txt",
                                "05-Zemax.zmx", "06-CodeV.seq", "07-Transparent.png"]

    init() {
        // Compare an atomic move of the entire directory with individual
        // coordinated writes at final URLs. Both use the same external app,
        // payloads, reboot and verification. No app-under-test URL injection.
        let arguments = ProcessInfo.processInfo.arguments
        let direct = arguments.contains("-publish-at-destination")
        let publishZIP = arguments.contains("-publish-zip")
        let finish = arguments.contains("-finish-unzip")
        readyName = publishZIP ? "unpack-ready" : "import-ready"
        let destination = URL.documentsDirectory.appendingPathComponent("ImportCheck", isDirectory: true)
        let manager = FileManager.default
        if publishZIP || finish {
            precondition(publishZIP != finish && !direct, "Choose one publication mode")
            do {
                for name in ["import-ready", "unpack-ready"] {
                    let marker = manager.temporaryDirectory.appendingPathComponent(name)
                    if manager.fileExists(atPath: marker.path) { try manager.removeItem(at: marker) }
                }
                try Self.prepareArchive(for: destination, finish: finish)
            } catch {
                preconditionFailure("Cannot prepare the synthetic ZIP or verify the extracted samples")
            }
            return
        }
        if manager.fileExists(atPath: destination.path) { return }
        let documents = direct ? destination : manager.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        func publish(_ target: URL, _ action: (URL) throws -> Void) {
            var issue: NSError?
            NSFileCoordinator().coordinate(writingItemAt: target, options: [], error: &issue) { url in
                do { try action(url) }
                catch { preconditionFailure("Cannot publish synthetic document") }
            }
            precondition(issue == nil)
        }
        if direct {
            publish(documents) { try manager.createDirectory(at: $0, withIntermediateDirectories: true) }
        } else {
            do { try manager.createDirectory(at: documents, withIntermediateDirectories: true) }
            catch { preconditionFailure("Cannot stage synthetic documents") }
        }
        for name in Self.names {
            let file = documents.appendingPathComponent(name)
            guard let source = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "ImportSamples")
                    ?? Bundle.main.url(forResource: name, withExtension: nil),
                  let sample = try? Data(contentsOf: source) else {
                preconditionFailure("Missing synthetic import document")
            }
            if direct {
                publish(file) { try sample.write(to: $0, options: .withoutOverwriting) }
            } else {
                do { try sample.write(to: file, options: .withoutOverwriting) }
                catch { preconditionFailure("Cannot write synthetic document") }
            }
        }
        if !direct {
            publish(destination) { try manager.moveItem(at: documents, to: $0) }
        }
    }

    /// Only Files extracts the archive. Keep its identity outside Documents
    /// so a later launch cannot delete a replacement with the same name.
    private static func prepareArchive(for folder: URL, finish: Bool) throws {
        let manager = FileManager.default
        let zip = folder.deletingLastPathComponent().appendingPathComponent("ImportCheck.zip")
        guard let library = manager.urls(for: .libraryDirectory, in: .userDomainMask).first,
              let samples = Bundle.main.resourceURL?.appendingPathComponent("ImportSamples", isDirectory: true)
        else { throw CocoaError(.fileNoSuchFile) }
        let receipt = library.appendingPathComponent("import-zip-owner")
        let payload = try Data(contentsOf: samples.appendingPathComponent(zip.lastPathComponent))
        guard payload.starts(with: [0x50, 0x4b, 0x03, 0x04]) else { throw CocoaError(.fileReadCorruptFile) }

        func verify(_ url: URL, against bytes: Data) throws -> [FileAttributeKey: Any] {
            let attributes = try manager.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.size] as? NSNumber)?.intValue == bytes.count,
                  try Data(contentsOf: url) == bytes else { throw CocoaError(.fileReadCorruptFile) }
            return attributes
        }
        func identity(_ url: URL) throws -> Data {
            let attributes = try verify(url, against: payload)
            guard let inode = attributes[.systemFileNumber] as? NSNumber,
                  let created = attributes[.creationDate] as? Date else { throw CocoaError(.fileReadUnknown) }
            return Data("\(inode.uint64Value)-\(created.timeIntervalSinceReferenceDate.bitPattern)".utf8)
        }

        var issue: NSError?
        var result: Result<Void, Error>?
        let coordinator = NSFileCoordinator()
        if finish {
            coordinator.coordinate(readingItemAt: folder, options: .withoutChanges,
                                   writingItemAt: zip, options: .forDeleting, error: &issue) { directory, file in
                result = Result {
                    let info = try manager.attributesOfItem(atPath: directory.path)
                    guard info[.type] as? FileAttributeType == .typeDirectory,
                          try Set(manager.contentsOfDirectory(atPath: directory.path)) == Set(names)
                    else { throw CocoaError(.fileReadCorruptFile) }
                    for name in names {
                        let expected = try Data(contentsOf: samples.appendingPathComponent(name))
                        _ = try verify(directory.appendingPathComponent(name), against: expected)
                    }
                    guard try identity(file) == Data(contentsOf: receipt) else { throw CocoaError(.fileReadCorruptFile) }
                    try manager.removeItem(at: file)
                }
            }
        } else {
            guard !manager.fileExists(atPath: folder.path) else { throw CocoaError(.fileWriteFileExists) }
            coordinator.coordinate(writingItemAt: zip, options: [], error: &issue) { file in
                result = Result {
                    try payload.write(to: file, options: .withoutOverwriting)
                    try identity(file).write(to: receipt, options: .atomic)
                }
            }
        }
        if let issue { throw issue }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        try result.get()
    }

    var body: some Scene {
        WindowGroup {
            Text("ITBFiles")
                .onAppear {
                    // A file can already be readable while NSFileCoordinator
                    // is finishing a write. Signal after the whole transaction
                    // and launch instead of stopping the writer mid-publish.
                    let ready = FileManager.default.temporaryDirectory.appendingPathComponent(readyName)
                    do { try Data("ready".utf8).write(to: ready, options: .atomic) }
                    catch { preconditionFailure("Cannot confirm fixture publication") }
                }
        }
    }
}
#endif
