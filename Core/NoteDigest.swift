import Foundation

/// Choose the engine on each request. Do not persist or mix partial model
/// responses with excerpts. Only a completed result may replace the draft.
struct NoteDigest {
    enum Source: Equatable { case model, offline, fallback }
    typealias Generator = (String, Progress) async throws -> String
    let heading: String
    let source: Source

    static func make(_ text: String, progress: Progress, generate: Generator? = nil) async throws -> Self {
        func check() throws {
            try Task.checkCancellation()
            if progress.isCancelled { throw CancellationError() }
        }
        try check()
        if let generate {
            do {
                let result = try await generate(text, progress)
                try check()
                guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SummarySections.Failure.noResult
                }
                return Self(heading: result, source: .model)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try check()
                // The system may advertise the model as ready and subsequently
                // fail to respond. Re-read the whole original locally.
            }
        }
        let heading = try await NoteHighlights.make(text, progress: progress)
        try check()
        return Self(heading: heading, source: generate == nil ? .offline : .fallback)
    }
}
