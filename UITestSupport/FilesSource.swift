#if targetEnvironment(simulator)
import SwiftUI

/// The source app publishes bundled samples through its own coordinated
/// writes. The test runner never inserts files into a running file provider.
@main
struct FilesSource: App {
    init() {
        // Publish the complete unzipped sample directory in one coordinated
        // move. Files should never index a partially written fixture.
        let destination = URL.documentsDirectory.appendingPathComponent("ImportCheck", isDirectory: true)
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) { return }
        let documents = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do { try manager.createDirectory(at: documents, withIntermediateDirectories: true) }
        catch { preconditionFailure("Cannot stage synthetic documents") }
        for name in ["01-Pages.pdf", "02-Scan.pdf", "03-Word.docx", "04-Windows.txt",
                     "05-Zemax.zmx", "06-CodeV.seq"] {
            let file = documents.appendingPathComponent(name)
            guard let source = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "ImportSamples")
                    ?? Bundle.main.url(forResource: name, withExtension: nil),
                  let sample = try? Data(contentsOf: source) else {
                preconditionFailure("Missing synthetic import document")
            }
            do { try sample.write(to: file, options: .withoutOverwriting) }
            catch { preconditionFailure("Cannot write synthetic document") }
        }
        var issue: NSError?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: [], error: &issue) { url in
            do { try manager.moveItem(at: documents, to: url) }
            catch { preconditionFailure("Cannot publish sample directory") }
        }
        precondition(issue == nil)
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
