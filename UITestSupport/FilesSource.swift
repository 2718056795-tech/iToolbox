#if targetEnvironment(simulator)
import SwiftUI

/// The source app publishes bundled samples through its own coordinated
/// writes. The test runner never inserts files into a running file provider.
@main
struct FilesSource: App {
    init() {
        let documents = URL.documentsDirectory
        for name in ["01-Pages.pdf", "02-Scan.pdf", "03-Word.docx", "04-Windows.txt",
                     "05-Zemax.zmx", "06-CodeV.seq"] {
            let file = documents.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            guard let source = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "ImportSamples")
                    ?? Bundle.main.url(forResource: name, withExtension: nil),
                  let sample = try? Data(contentsOf: source) else {
                preconditionFailure("Missing synthetic import document")
            }
            var issue: NSError?
            NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &issue) { url in
                do { try sample.write(to: url, options: .withoutOverwriting) }
                catch { preconditionFailure("Cannot publish synthetic import document") }
            }
            precondition(issue == nil)
        }
    }

    var body: some Scene {
        WindowGroup { Text("ITBFiles") }
    }
}
#endif
