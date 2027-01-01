import Foundation
#if canImport(PDFKit)
import PDFKit
#endif

enum LibrarySearch {
    static let pdfByteLimit = 128 * 1024 * 1024
    enum Scope: Hashable, Sendable { case all, details, contents }
    enum Match: Equatable, Sendable {
        case name, tag, operation, date
        case body(excerpt: String, page: Int?)
    }

    struct Hit: Identifiable, Sendable {
        let file: LibraryFile
        let match: Match
        var id: LibraryFile.ID { file.id }
    }

    struct Report: Sendable {
        var hits = [Hit]()
        var unsupported = 0
        var unreadable = 0
        var noText = 0
        var skippedPages = 0
    }

    /// Search one document at a time. Keep only the first matching excerpt per file.
    static func search(_ files: [LibraryFile], query: String, scope: Scope, progress: Progress? = nil) throws -> Report {
        var report = Report()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return report }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd"
        for file in files {
            try check(progress)
            defer { progress?.completedUnitCount += 1 }
            if scope != .contents {
                let match: Match?
                if contains(file.id.name, term) { match = .name }
                else if file.labels.tags.contains(where: { contains($0, term) }) { match = .tag }
                else if contains(file.operation, term) { match = .operation }
                else if contains(date.string(from: file.saved), term) { match = .date }
                else { match = nil }
                if let match {
                    report.hits.append(Hit(file: file, match: match))
                    continue
                }
            }
            guard scope != .details else { continue }
            do {
                func contents() throws -> Result {
                    guard try file.id.observed?.matches(file.url) != false else { throw Failure.unavailable }
                    let result = try read(file.url, term: term, progress: progress, skippedPages: &report.skippedPages)
                    guard try file.id.observed?.matches(file.url) != false else { throw Failure.unavailable }
                    return result
                }
                #if canImport(ObjectiveC)
                let result = try autoreleasepool { try contents() }
                #else
                let result = try contents()
                #endif
                switch result {
                case .found(let match): report.hits.append(Hit(file: file, match: match))
                case .unsupported: report.unsupported += 1
                case .noText: report.noText += 1
                case .absent: break
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                report.unreadable += 1
            }
        }
        try check(progress)
        return report
    }

    private static func check(_ progress: Progress?) throws {
        try Task.checkCancellation()
        if progress?.isCancelled == true { throw CancellationError() }
    }

    private static func contains(_ string: String, _ term: String) -> Bool {
        string.range(of: term, options: [.caseInsensitive, .widthInsensitive]) != nil
    }

    // PDF text layers often insert a space or line break between adjacent Chinese glyphs.
    // Keep normal spacing for direct matches. Never merge unrelated Latin words or numbers.
    private static func excerpt(_ text: String, term: String, progress: Progress?) throws -> String? {
        try check(progress)
        func fragment(_ searchable: String, _ needle: String, original: String? = nil) -> String? {
            guard let match = searchable.range(of: needle, options: [.caseInsensitive, .widthInsensitive]) else { return nil }
            let source = original ?? searchable
            // Only substitute single BMP scalars. Keep the source spelling in the excerpt.
            guard let range = Range(NSRange(match, in: searchable), in: source) else { return nil }
            let start = source.index(range.lowerBound, offsetBy: -24, limitedBy: source.startIndex) ?? source.startIndex
            let end = source.index(range.lowerBound, offsetBy: 64, limitedBy: source.endIndex) ?? source.endIndex
            let body = source[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // Avoid keeping the original string alive through a substring.
            return (start == source.startIndex ? "" : "…") + String(body.prefix(88)) + (end == source.endIndex ? "" : "…")
        }
        if let result = fragment(text, term) { return result }
        guard term.unicodeScalars.contains(where: { SearchIdeographs.scalar($0).properties.isIdeographic }) else { return nil }
        func compact(_ input: String) throws -> (search: String, original: String?) {
            var output = ""
            var original: String?
            var previousHan = false
            var space = false
            for (offset, scalar) in input.unicodeScalars.enumerated() {
                if offset.isMultiple(of: 8192) { try check(progress) }
                if scalar.properties.isWhitespace || scalar.value == 0x200B {
                    space = true
                    continue
                }
                let key = SearchIdeographs.scalar(scalar)
                let han = key.properties.isIdeographic
                if space && !(previousHan && han) {
                    output.append(" ")
                    original?.append(" ")
                }
                if key != scalar && original == nil { original = output }
                output.unicodeScalars.append(key)
                original?.unicodeScalars.append(scalar)
                space = false
                previousHan = han
            }
            return (output, original)
        }
        let normalized = try compact(text)
        return try fragment(normalized.search, compact(term).search, original: normalized.original)
    }

    private enum Result { case found(Match), absent, noText, unsupported }
    private enum Failure: Error { case unavailable }

    private static func read(_ url: URL, term: String, progress: Progress?, skippedPages: inout Int) throws -> Result {
        let ext = url.pathExtension.lowercased()
        guard ["txt", "docx", "md", "markdown", "pdf"].contains(ext) else { return .unsupported }
        guard url.isFileURL else { throw Failure.unavailable }
        // The same URL may already have been searched. Foundation can keep the
        // previous fileSizeKey after the file is replaced with shorter bytes.
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let info = try fresh.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0 else {
            throw Failure.unavailable
        }
        if ext == "pdf" {
            #if canImport(PDFKit)
            guard size <= pdfByteLimit else { throw Failure.unavailable }
            let doc = try PDFProcessor.openForCopying(url)
            guard doc.pageCount <= PDFBook.limit else { throw Failure.unavailable }
            var hasText = false
            let initialSkipped = skippedPages
            for index in 0..<doc.pageCount {
                try check(progress)
                let match: String? = try autoreleasepool {
                    guard let page = doc.page(at: index) else {
                        skippedPages += 1
                        return nil
                    }
                    // Fail closed before asking PDFKit for any text or character counts.
                    do {
                        guard try PDFTextVisibility.mayIndex(page),
                              page.numberOfCharacters <= DocumentMarkdown.outputLimit else {
                            skippedPages += 1
                            return nil
                        }
                    } catch is CancellationError { throw CancellationError() }
                    catch {
                        skippedPages += 1
                        return nil
                    }
                    guard let text = page.string, text.contains(where: { !$0.isWhitespace }) else { return nil }
                    hasText = true
                    return try excerpt(text, term: term, progress: progress)
                }
                if let match { return .found(.body(excerpt: match, page: index + 1)) }
            }
            return hasText || initialSkipped != skippedPages ? .absent : .noText
            #else
            return .unsupported
            #endif
        }
        // Reuse the importer's bounded DOCX body parser and lossless GB18030/UTF-16 decoding.
        let markdown = try DocumentMarkdown.convert(url, title: "")
        let text = ext == "md" || ext == "markdown" ? markdown : try PlainNoteText.render(markdown)
        guard let match = try excerpt(text, term: term, progress: progress) else { return .absent }
        return .found(.body(excerpt: match, page: nil))
    }
}
