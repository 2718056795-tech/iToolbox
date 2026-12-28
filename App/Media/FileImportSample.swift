#if DEBUG && targetEnvironment(simulator)
import AVFoundation
import CoreImage
import UIKit
import UniformTypeIdentifiers

/// Simulate one non-interruptible provider call. The flag is protected
/// because the original read and its retry execute on different threads.
private final class FolderReadDelay: @unchecked Sendable {
    private let lock = NSLock()
    private var first = true
    private let retry = DispatchSemaphore(value: 0)

    func untilRetry() {
        let shouldWait = lock.withLock {
            defer { first = false }
            return first
        }
        if shouldWait {
            _ = retry.wait(timeout: .now() + 35)
        } else {
            retry.signal()
        }
    }
}

/// Only seed Documents. The picker and filtered list tests each choose their
/// own files and go through the app's regular import path.
@MainActor
enum FileImportSample {
    static func preparePasteIfRequested() {
        // Only the disposable UI test simulator receives a synthetic paste.
        guard ProcessInfo.processInfo.arguments.contains("-itb-paste-fixture"),
              let directory = directoryIfRequested(),
              let data = try? Data(contentsOf: directory.appendingPathComponent("ITBPickerPages.pdf")) else { return }
        UIPasteboard.general.setItems([[UTType.pdf.identifier: data]], options: [
            .localOnly: true, .expirationDate: Date().addingTimeInterval(90)
        ])
    }

    /// Reproduce a provider whose initial read outlives the retry. The
    /// directory, filter, selection, decoder and output stay on their real paths.
    static func delayedListing(folder: FilteredFolder, format: ImportFormat) -> FolderListing? {
        let arguments = ProcessInfo.processInfo.arguments
        guard Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true,
              arguments.contains("-itb-delayed-folder-fixture"), arguments.contains("-itb-codes-fixture"),
              folder.url.lastPathComponent == "Codes" else { return nil }
        let delay = FolderReadDelay()
        return FolderListing { cancelled in
            delay.untilRetry()
            return try folder.files(matching: format, isCancelled: cancelled)
        }
    }

    static func directoryIfRequested() -> URL? {
        guard ProcessInfo.processInfo.arguments.contains("-itb-picker-fixture"),
              Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true else { return nil }
        if ProcessInfo.processInfo.arguments.contains("-itb-ledger-fixture") {
            let sample = URL.documentsDirectory.appending(path: "Ledger", directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
                let file = sample.appending(path: "ITBPickerLedger.pdf")
                if !FileManager.default.fileExists(atPath: file.path) {
                    try LedgerFixture.make().write(to: file, options: .withoutOverwriting)
                }
                return sample
            } catch { return nil }
        }
        let codes = ProcessInfo.processInfo.arguments.contains("-itb-codes-fixture")
        let directory = codes ? URL.documentsDirectory.appending(path: "Codes", directoryHint: .isDirectory)
                              : URL.documentsDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if codes {
                let file = directory.appending(path: "ITBPickerLabel.png")
                guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw CocoaError(.fileReadCorruptFile) }
                filter.setValue(Data("ITB-QR-00042".utf8), forKey: "inputMessage")
                guard let raw = filter.outputImage,
                      let mark = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(raw, from: raw.extent)
                else { throw CocoaError(.fileReadCorruptFile) }
                let length = CGFloat(mark.width * 16)
                let picture = Imaging.canvas(CGSize(width: length + 160, height: length + 160)) { ctx in
                    ctx.interpolationQuality = .none
                    UIImage(cgImage: mark).draw(in: CGRect(x: 80, y: 80, width: length, height: length))
                }
                guard let data = picture.pngData() else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: file, options: .atomic)
                return directory
            }
            let text = directory.appendingPathComponent("ITBPickerText.txt")
            if !FileManager.default.fileExists(atPath: text.path) {
                try Data("ITBTEXTPROOF\n中文文档导入成功。".utf8).write(to: text, options: .withoutOverwriting)
            }
            let word = directory.appendingPathComponent("ITBPickerWord.docx")
            if !FileManager.default.fileExists(atPath: word.path) {
                guard let data = Data(base64Encoded: wordPackage, options: .ignoreUnknownCharacters) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try data.write(to: word, options: .withoutOverwriting)
            }
            let pdf = directory.appendingPathComponent("ITBPickerPages.pdf")
            if !FileManager.default.fileExists(atPath: pdf.path) {
                let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 560))
                let data = renderer.pdfData { context in
                    for marker in ["ITBPDFFIRST", "ITBPDFSECOND"] {
                        context.beginPage()
                        (marker as NSString).draw(at: CGPoint(x: 36, y: 50), withAttributes: [
                            .font: UIFont.systemFont(ofSize: 26, weight: .semibold),
                            .foregroundColor: UIColor.black
                        ])
                    }
                }
                try data.write(to: pdf, options: .withoutOverwriting)
            }
            if ProcessInfo.processInfo.arguments.contains("-itb-folder-fixture") {
                if ProcessInfo.processInfo.arguments.contains("-itb-scan-fixture") {
                    let source = directory.appendingPathComponent("ITBPickerScan.pdf")
                    if !FileManager.default.fileExists(atPath: source.path) {
                        let box = CGRect(x: 0, y: 0, width: 520, height: 320)
                        let image = UIGraphicsImageRenderer(bounds: box).image { canvas in
                            UIColor.white.setFill()
                            canvas.fill(box)
                            for (index, text) in ["海边的灯塔", "OCEAN GARDEN"].enumerated() {
                                (text as NSString).draw(at: CGPoint(x: 42, y: 86 + index * 76), withAttributes: [
                                    .font: UIFont.systemFont(ofSize: 42, weight: .medium),
                                    .foregroundColor: UIColor.black
                                ])
                            }
                        }
                        let data = UIGraphicsPDFRenderer(bounds: box).pdfData { context in
                            context.beginPage()
                            image.draw(in: box)
                        }
                        try data.write(to: source, options: .withoutOverwriting)
                    }
                }
                let subtitle = directory.appendingPathComponent("ITBPickerCues.srt")
                if !FileManager.default.fileExists(atPath: subtitle.path) {
                    let cues = "1\r\n00:01:26,000 --> 00:01:28,000\r\n海边的灯塔\r\n"
                    try Data(cues.utf8).write(to: subtitle, options: .withoutOverwriting)
                }
                let broken = directory.appendingPathComponent("ITBPickerBroken.pdf")
                if !FileManager.default.fileExists(atPath: broken.path) {
                    try Data("%PDF-1.7\nTruncated file".utf8).write(to: broken, options: .withoutOverwriting)
                }
                let image = directory.appendingPathComponent("ITBPickerWrong.png")
                if !FileManager.default.fileExists(atPath: image.path) {
                    let bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
                    let data = UIGraphicsImageRenderer(size: bounds.size).pngData { context in
                        UIColor.systemBlue.setFill()
                        context.fill(bounds)
                    }
                    try data.write(to: image, options: .withoutOverwriting)
                }
                if ProcessInfo.processInfo.arguments.contains("-itb-interrupted-fixture") {
                    let stereo = directory.appendingPathComponent("ITBSpeechStereo.wav")
                    if !FileManager.default.fileExists(atPath: stereo.path) {
                        try makeRecoveryAudio(at: stereo)
                    }
                } else if ProcessInfo.processInfo.arguments.contains("-itb-speech-fixture") {
                    guard let source = Bundle.main.url(forResource: "ITBSpeech", withExtension: "m4a") else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    let audio = directory.appendingPathComponent(source.lastPathComponent)
                    if !FileManager.default.fileExists(atPath: audio.path) {
                        try FileManager.default.copyItem(at: source, to: audio)
                    }
                    if ProcessInfo.processInfo.arguments.contains("-itb-movie-speech-fixture") {
                        guard let movie = Bundle.main.url(forResource: "ITBSpeechVideo", withExtension: "mp4") else {
                            throw CocoaError(.fileNoSuchFile)
                        }
                        let destination = directory.appendingPathComponent(movie.lastPathComponent)
                        if !FileManager.default.fileExists(atPath: destination.path) {
                            try FileManager.default.copyItem(at: movie, to: destination)
                        }
                    }
                }
            }
            return directory
        } catch {
            assertionFailure("Cannot create document picker samples: \(error.localizedDescription)")
            return nil
        }
    }

    // 90 seconds of stereo PCM, with a tone only on the right. Use the
    // normal picker, copy, asset export and downmix before fault injection.
    private static func makeRecoveryAudio(at url: URL) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100,
                                         channels: 2, interleaved: true) else { throw CocoaError(.fileWriteUnknown) }
        let writer = try AVAudioFile(forWriting: url, settings: format.settings)
        defer { if #available(iOS 18, *) { writer.close() } }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 44_100),
              let data = buffer.floatChannelData else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = 44_100
        for frame in 0..<44_100 {
            data[0][frame] = 0
            data[1][frame] = Float(0.6 * sin(Double(frame) * 2 * .pi * 440 / 44_100))
        }
        for _ in 0..<90 { try writer.write(from: buffer) }
    }

    // Minimal OOXML package: content types, root relationship, one paragraph
    // containing ITBWORDPROOF in word/document.xml, no external references.
    private static let wordPackage = """
        UEsDBBQAAAAIAAAAIQB0JJxTuwAAAD4BAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbJWQuQ7CMAyGX6XKiqgRAwNquwArMPAC
        Vuq2EbkUuxxvT8o1sDHa//FZrk73SFzcnPVcq0EkrgFYD+SQyxDJZ6ULyaHkMfUQUZ+xJ1guFivQwQt5mcvUoZpqSx2OVord
        La/ZBF+rRJZVsXkZJ1atMEZrNErW4eLbH8r8TShz8unhwUSeZYOCpjpcKCXTUnHEJHt0uQ6uIbXQBj26jCgn41+80HVG0zc/
        tcUUNDEb3ztbfhWHxn/ugOfbmgdQSwMEFAAAAAgAAAAhAGF7L0OJAAAA8gAAAAsAAABfcmVscy8ucmVsc43POw4CIRAG4KsQ
        DrCzWlgYoLLZ1ngBAsMjLo8MGPX2UlisxsJy5p98f0accdU9ltxCrI090pqb5KH3egRoJmDSbSoV80hcoaT7GMlD1eaqPcJ+
        ng9AW4MrsTXZYiWnxe44uzwr/mMX56LBUzG3hLn/qPi6GLImj13yeyEL9r2eBstBCfh4Ub0AUEsDBBQAAAAAAAAAIQBlFGVB
        ngAAAJ4AAAARAAAAd29yZC9kb2N1bWVudC54bWw8dzpkb2N1bWVudCB4bWxuczp3PSJodHRwOi8vc2NoZW1hcy5vcGVueG1s
        Zm9ybWF0cy5vcmcvd29yZHByb2Nlc3NpbmdtbC8yMDA2L21haW4iPjx3OmJvZHk+PHc6cD48dzpyPjx3OnQ+SVRCV09SRFBS
        T09GPC93OnQ+PC93OnI+PC93OnA+PC93OmJvZHk+PC93OmRvY3VtZW50PlBLAQIUAxQAAAAIAAAAIQB0JJxTuwAAAD4BAAAT
        AAAAAAAAAAAAAACAAQAAAABbQ29udGVudF9UeXBlc10ueG1sUEsBAhQDFAAAAAgAAAAhAGF7L0OJAAAA8gAAAAsAAAAAAAAA
        AAAAAIAB7AAAAF9yZWxzLy5yZWxzUEsBAhQDFAAAAAAAAAAhAGUUZUGeAAAAngAAABEAAAAAAAAAAAAAAIABngEAAHdvcmQv
        ZG9jdW1lbnQueG1sUEsFBgAAAAADAAMAuQAAAGsCAAAAAA==
        """
}
#endif
