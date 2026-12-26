#if targetEnvironment(simulator)
import SwiftUI

/// The source app publishes bundled samples through its own coordinated
/// writes. The test runner never inserts files into a running file provider.
@main
struct FilesSource: App {
    init() {
        // Give each sample its own coordinated write at the provider path.
        let destination = URL.documentsDirectory.appendingPathComponent("ImportCheck", isDirectory: true)
        let manager = FileManager.default
        let coordinator = NSFileCoordinator()
        if !manager.fileExists(atPath: destination.path) {
            var issue: NSError?
            coordinator.coordinate(writingItemAt: destination, options: [], error: &issue) { directory in
                do { try manager.createDirectory(at: directory, withIntermediateDirectories: true) }
                catch { preconditionFailure("Cannot create sample directory: \(error)") }
            }
            precondition(issue == nil, "Could not coordinate the sample directory")
        }
        for name in ["01-Pages.pdf", "02-Scan.pdf", "03-Word.docx", "04-Windows.txt",
                     "05-Zemax.zmx", "06-CodeV.seq"] {
            let file = destination.appendingPathComponent(name)
            guard !manager.fileExists(atPath: file.path) else { continue }
            guard let source = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "ImportSamples")
                    ?? Bundle.main.url(forResource: name, withExtension: nil),
                  let sample = try? Data(contentsOf: source) else {
                preconditionFailure("Missing synthetic import document")
            }
            var issue: NSError?
            coordinator.coordinate(writingItemAt: file, options: [], error: &issue) { url in
                guard !manager.fileExists(atPath: url.path) else { return }
                do { try sample.write(to: url, options: .withoutOverwriting) }
                catch { preconditionFailure("Cannot write synthetic document \(name): \(error)") }
            }
            precondition(issue == nil, "Could not coordinate sample \(name)")
        }
    }

    var body: some Scene {
        WindowGroup { Text("ITBFiles") }
    }
}
#endif
