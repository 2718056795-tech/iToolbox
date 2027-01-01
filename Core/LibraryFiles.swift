import Foundation

/// A published name never changes within a batch. A rename publishes a new batch.
/// The ordinal is deliberately absent so deleting a sibling cannot move a label.
struct LibraryFile: Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let batch: UUID
        let name: String
        // Deletion receives just the ID. Carry the observed file with it, but
        // keep the existing lookup key for labels, searches and SwiftUI rows.
        var observed: LibraryStorage.Copy?

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.batch == rhs.batch && lhs.name == rhs.name }
        func hash(into hasher: inout Hasher) {
            hasher.combine(batch)
            hasher.combine(name)
        }
    }

    let id: ID
    let url: URL
    let saved: Date
    let operation: String
    let labels: LibraryLabels

    static func validName(_ name: String) -> Bool {
        // A combining mark can make a separator part of a larger Character.
        !name.isEmpty && name.unicodeScalars.first != "." && !name.unicodeScalars.contains("/") && !name.utf8.contains(0)
    }

    enum Filter: Hashable {
        case all, favorites, recent
    }

    /// Input is already in processing order. Preserve it for ties and within each batch.
    static func filtered(_ files: [Self], by filter: Filter, tag: String?) -> [Self] {
        let tagged = files.filter { file in
            guard let tag else { return true }
            return file.labels.tags.contains { LibraryLabels.key($0) == LibraryLabels.key(tag) }
        }
        switch filter {
        case .all: return tagged
        case .favorites: return tagged.filter { $0.labels.favorite }
        case .recent:
            return tagged.filter { $0.labels.lastOpened != nil }.sorted {
                ($0.labels.lastOpened ?? .distantPast) > ($1.labels.lastOpened ?? .distantPast)
            }
        }
    }
}

struct LibraryLabels: Codable, Equatable, Sendable {
    var favorite = false
    var tags: [String] = []
    var lastOpened: Date?

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func unique(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.compactMap { value in
            let tag = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, seen.insert(key(tag)).inserted else { return nil }
            return tag
        }
    }

    static let countLimit = 12
    static let lengthLimit = 32

    static func valid(_ tags: [String]) -> Bool {
        tags.count <= countLimit && tags.allSatisfy {
            !$0.isEmpty && $0.count <= lengthLimit && $0.utf8.count <= 256 &&
                $0.rangeOfCharacter(from: .controlCharacters) == nil
        }
    }
}

/// Only an explicit search submission is eligible. No excerpts or extracted text are persisted.
struct LibrarySearchHistory: Codable, Equatable, Sendable {
    private(set) var terms: [String] = []
    static let limit = 12

    // Apply the same limits to a decoded file before showing or editing it.
    var isValid: Bool {
        terms.count <= Self.limit && terms.allSatisfy(Self.accepts) && LibraryLabels.unique(terms) == terms
    }

    private static func accepts(_ term: String) -> Bool {
        !term.isEmpty && term.utf8.count <= 512 && term.rangeOfCharacter(from: .controlCharacters) == nil
    }

    mutating func submit(_ query: String) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.accepts(term) else { return }
        terms = Array(LibraryLabels.unique([term] + terms).prefix(Self.limit))
    }

    mutating func remove(_ term: String) {
        terms.removeAll { $0 == term }
    }
}
