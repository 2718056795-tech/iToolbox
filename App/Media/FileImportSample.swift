#if DEBUG && targetEnvironment(simulator)
import UIKit
import UniformTypeIdentifiers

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

    static func directoryIfRequested() -> URL? {
        guard ProcessInfo.processInfo.arguments.contains("-itb-picker-fixture"),
              Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true else { return nil }
        let directory = URL.documentsDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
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
                if ProcessInfo.processInfo.arguments.contains("-itb-speech-fixture") {
                    guard let source = Bundle.main.url(forResource: "ITBSpeech", withExtension: "m4a") else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    let audio = directory.appendingPathComponent(source.lastPathComponent)
                    if !FileManager.default.fileExists(atPath: audio.path) {
                        try FileManager.default.copyItem(at: source, to: audio)
                    }
                }
            }
            return directory
        } catch {
            assertionFailure("Cannot create document picker samples: \(error.localizedDescription)")
            return nil
        }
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
