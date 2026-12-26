#if DEBUG && targetEnvironment(simulator)
import UIKit

/// In-memory examples for the report sheet only. No sample enters ChargeHistory.
@MainActor
enum ReportSample {
    nonisolated static let requested = ProcessInfo.processInfo.arguments.contains("-itb-report-fixture") ||
        ProcessInfo.processInfo.arguments.contains("-itb-report-no-power-fixture")
    private static let watts: Double? = ProcessInfo.processInfo.arguments.contains("-itb-report-no-power-fixture") ? nil : 12
    static let original = entry(privateFields: true, watts: watts)

    private static func entry(privateFields: Bool, watts: Double?) -> ChargeEntry {
        let start = Date(timeIntervalSinceReferenceDate: privateFields ? 600_000_000 : 200_000_000)
        var sample = ChargeEntry(id: UUID(), start: start, end: start.addingTimeInterval(120),
                                 initialTemperature: nil, finalTemperature: nil,
                                 identity: privateFields ? "ITBReportPrivateAdapter" : nil)
        if privateFields {
            sample.note = "ITBReportPrivateNote"
            sample.cable = "ITBReportPrivateCable"
            sample.load = .heavy
        }
        if let watts {
            for _ in 0..<120 { sample.input.observe(watts, previous: watts, elapsed: 1) }
        }
        sample.record(.disconnect, at: sample.end)
        return sample
    }

    // Compare the actual share image against two renders of the same card.
    // Changing private fields must have no effect, changing visible metrics must.
    static func check(_ image: UIImage?, render: (ChargeEntry) -> UIImage?) -> String {
        guard let original = pixels(image),
              let redacted = pixels(render(entry(privateFields: false, watts: watts))),
              let changed = pixels(render(entry(privateFields: false, watts: 18))) else { return "render-failed" }
        guard original == redacted else { return "private-fields-changed-image" }
        guard original != changed else { return "missing-public-data" }
        return "pixels-verified"
    }

    // Normalize the bitmap so encoder metadata and row padding cannot affect equality.
    private static func pixels(_ image: UIImage?) -> Data? {
        guard let source = image?.cgImage, source.width > 100, source.height > 100 else { return nil }
        let stride = source.width * 4
        var data = Data(count: source.height * stride)
        let drawn = data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: source.width, height: source.height,
                                          bitsPerComponent: 8, bytesPerRow: stride,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            // Reject a uniform or entirely transparent bitmap even when its dimensions are valid.
            let rgba = bytes.bindMemory(to: UInt32.self)
            return rgba.dropFirst().contains { $0 != rgba[0] }
        }
        return drawn ? data : nil
    }
}
#endif
