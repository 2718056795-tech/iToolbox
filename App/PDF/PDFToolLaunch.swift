import SwiftUI

/// Each presentation has its own identity, even when reopening the same PDF.
struct PDFToolLaunch: Identifiable {
    enum Kind: CaseIterable {
        case number, stamp, diff, privacy
    }

    let id = UUID()
    let kind: Kind
    let input: PDFToolFile

    @MainActor @ViewBuilder var destination: some View {
        switch kind {
        case .number: PDFPageNumberView(input: input)
        case .stamp: PDFStampView(input: input)
        case .diff: PDFDiffView(input: input)
        case .privacy: PDFPrivacyView(input: input)
        }
    }
}
