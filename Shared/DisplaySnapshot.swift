import Foundation
import ActivityKit

struct DisplaySnapshot: Codable, Hashable {
    let updatedAt: Date
    let watts: Double?
    let percent: Int?
    var paused: Bool

    var activityExpiry: Date { updatedAt.addingTimeInterval(45) }
    var widgetExpiry: Date { updatedAt.addingTimeInterval(180) }

    static let widgetKind = "ToolboxPowerSnapshot"
    static var sharedFile: URL? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String,
              !id.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)?
            .appendingPathComponent("PowerSnapshot.json")
    }
}

struct DisplayAttributes: ActivityAttributes {
    typealias ContentState = DisplaySnapshot
}
