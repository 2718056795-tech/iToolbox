import Foundation

enum PermissionPurpose {
    // iOS applies permission checks to the app that hosts the process.
    // Some containers also expose the guest as the main bundle.
    static func has(_ key: String, or alternative: String? = nil) -> Bool {
        let apps = [Bundle.main] + Bundle.allBundles.filter { $0.bundleURL.pathExtension == "app" }
        let keys = [key, alternative].compactMap { $0 }
        return apps.allSatisfy { bundle in
            keys.contains { name in
                let text = bundle.object(forInfoDictionaryKey: name) as? String
                return text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }
        }
    }
}
