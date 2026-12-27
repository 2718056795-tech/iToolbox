#if targetEnvironment(simulator)
import SwiftUI

/// The source app publishes bundled samples through its own coordinated
/// writes. The test runner never inserts files into a running file provider.
@main
struct FilesSource: App {
    init() {
        // Compare an atomic move of the entire directory with individual
        // coordinated writes at final URLs. Both use the same external app,
        // payloads, reboot and verification. No app-under-test URL injection.
        let direct = ProcessInfo.processInfo.arguments.contains("-publish-at-destination")
        let destination = URL.documentsDirectory.appendingPathComponent("ImportCheck", isDirectory: true)
        let manager = FileManager.default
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
        for name in ["01-Pages.pdf", "02-Scan.pdf", "03-Word.docx", "04-Windows.txt",
                     "05-Zemax.zmx", "06-CodeV.seq", "07-Transparent.png"] {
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

    var body: some Scene {
        WindowGroup {
            Text("ITBFiles")
                .onAppear {
                    // A file can already be readable while NSFileCoordinator
                    // is finishing a write. Signal after the whole transaction
                    // and launch instead of stopping the writer mid-publish.
                    let ready = FileManager.default.temporaryDirectory.appendingPathComponent("import-ready")
                    do { try Data("ready".utf8).write(to: ready, options: .atomic) }
                    catch { preconditionFailure("Cannot confirm fixture publication") }
                }
        }
    }
}
#endif
