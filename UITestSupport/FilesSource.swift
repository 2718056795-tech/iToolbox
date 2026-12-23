#if targetEnvironment(simulator)
import SwiftUI

/// On the disposable phone, vend real local documents from a second bundle.
/// Only this bundle exposes its Documents directory to the Files application.
@main
struct FilesSource: App {
    var body: some Scene {
        WindowGroup { Text("ITBFiles") }
    }
}
#endif
